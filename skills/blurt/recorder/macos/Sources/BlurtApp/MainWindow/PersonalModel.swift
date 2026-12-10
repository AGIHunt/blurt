// The personal model (专属模型; docs/design/personal-model.md), the app's side of scripts/personal_model.py: one object
// that asks the script, keeps its last answer for the page (PersonalModelPage.swift) and carries a training along while
// the page isn't open. What the page shows is decided in BlurtCore (PersonalModel.screen).
//
//  • Off unless Settings → Dictation → Advanced → Personal Model is on: no timer, no process, no tab, and dictation on the
//    stock model (transcribe.py personal_folder), so the speech server is made to load again either way.
//  • `refresh` does whatever comes next (send, ask, fetch, put the model together) and may take minutes. It runs after
//    start and answer, when the page opens, once a minute while a training is under way, and at launch only when there is
//    one ($BLURT_HOME/personal-model/job/job.json) — never two at once. Cancel ends the running one first.
//  • While the recordings are being sent and the page is open, `status --offline` every 2 s gives the bytes sent.
//  • Sentences to check, a finished or a failed training: one system notification while Blurt isn't in front, else one
//    line on the island; either opens the page. Nothing when the page is already being looked at, or while recording.
//  • After `use`, dictation's models are read again and the warm speech server loads the other one, as after a choice in
//    Settings (DictationModels).
import AppKit
import AVFoundation
import Combine
import SwiftUI
import BlurtCore

@MainActor
final class PersonalModelStore: ObservableObject {
    static let shared = PersonalModelStore()
    nonisolated static let notificationID = "personal_model"
    nonisolated static var enabled: Bool { Config.shared[PersonalModel.onKey] as? Bool ?? false }
    nonisolated static var root: URL { BlurtPaths.home.appendingPathComponent("personal-model") }

    /// A view that takes the page over while it is worked in.
    enum Focus { case cards, review }
    enum Sheet: String, Identifiable { case choose, start; var id: String { rawValue } }
    enum Question: Equatable { case cancelTraining, delete(String), deleteAll }
    /// What a press is still doing (its button shows the spinner).
    enum Work: Equatable { case use(String), stock, delete(String), deleteAll, cancel, retry }

    @Published private(set) var on = PersonalModelStore.enabled
    @Published private(set) var status: PersonalModel.Status?
    @Published private(set) var unreadable = false
    /// Start was pressed: the recordings are being packed (`start`)
    @Published private(set) var packing = false
    /// the page is back at choosing recordings though there is a finished training
    @Published var again = false
    /// why the last refresh didn't go through (a code)
    @Published private(set) var trouble: String?
    /// what the user just asked for and didn't get (a sentence)
    @Published var problem: String?
    @Published private(set) var work: Work?
    @Published private(set) var apps: [PersonalModel.SourceApp] = []
    @Published private(set) var sourcesRead = false
    @Published private(set) var sourcesFailed = false
    @Published var chosen: Set<String> = []
    @Published private(set) var mostMinutes = 0.0
    @Published private(set) var cases: [String: [PersonalModel.Case]] = [:]
    @Published var focus: Focus? { didSet { if focus != oldValue { focusChanged(oldValue) } } }
    @Published var sheet: Sheet?
    @Published var question: Question?

    let cards = PersonalCardsModel()
    let review = PersonalReviewModel()
    let audio = PersonalAudio()

    /// The page is showing (DictationPage).
    private(set) var visible = false
    private var refreshing = false
    private var process: Process?
    private var packer: Process?
    private var readDictations = -1
    private var afterRefresh: (() -> Void)?
    private var minute: Timer?
    private var polling = false
    private var readingSources = false
    private var keys: Any?
    private var subs: [AnyCancellable] = []

    private init() {
        cards.store = self
        review.store = self
        // the two focused views' own changes redraw nothing here; the total on the page follows the cards
        subs.append(cards.$cards.sink { [weak self] _ in self?.objectWillChange.send() })
    }

    var screen: PersonalModel.Screen {
        PersonalModel.screen(status, packing: packing, again: again, trouble: trouble, unreadable: unreadable)
    }

    var tally: PersonalModel.Tally {
        let l = status?.library ?? .init()
        return .init(chosen: PersonalModel.minutes(apps, chosen: chosen), cards: l.cardMinutes, set: l.setMinutes, least: status?.least ?? 6)
    }

    // MARK: on, off, shown

    func setOn(_ v: Bool) {
        Config.shared.set(PersonalModel.onKey, v ? true : nil)
        on = v
        emit(["event": "personal_model", "action": v ? "on" : "off"])
        if v { resume() } else { stopAll() }
        // dictation goes to the stock model with it off, and back with it on
        if Config.shared["record.dictation.personal_model"] != nil { applyModel() }
    }

    private static var underWay: Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent("job/job.json").path) }

    /// At launch, a little later: a training left under way goes on.
    func install() {
        guard Self.enabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in MainActor.assumeIsolated { self?.resume() } }
    }

    private func resume() {
        guard Self.enabled, Self.underWay else { return }
        // where it stood first: what the refresh then changes is news
        ask(offline: true) { [weak self] in self?.refresh() }
    }

    private func stopAll() {
        minute?.invalidate()
        minute = nil
        process?.terminate()
        packer?.terminate()
        packing = false
        polling = false
        focus = nil
        sheet = nil
        question = nil
    }

    func didShow() {
        guard Self.enabled, !visible else { return }
        visible = true
        startKeys()
        // what is on this Mac at once, then the service's part
        ask(offline: true) { [weak self] in
            guard let self else { return }
            if let j = self.status?.job, !j.failed { self.refresh() } else { self.ask(offline: false) }
            self.loadForScreen()
        }
        if focus == .cards { cards.enter(again: true) }
    }

    func didHide() {
        guard visible else { return }
        visible = false
        cards.leave()               // a recording under way is kept
        audio.stop()
        if let k = keys { NSEvent.removeMonitor(k) }
        keys = nil
    }

    func openPage() {
        guard Self.enabled else { return }
        MainWindowController.shared.showDictation()
        MainWindowController.shared.dictation.model.tab = .personal
    }

    /// What the state on show needs besides the status: the dictations to choose from, a finished model's sentences.
    private func loadForScreen() {
        switch screen {
        case .start: loadSources()          // each time: dictations were added, or deleted, since
        case .finished(let id): loadCases(id)
        default: break
        }
    }

    // MARK: the script

    private func call(_ args: [String], _ body: [String: Any]? = nil, timeout: TimeInterval = 60, started: ((Process) -> Void)? = nil,
                      done: @escaping @MainActor (Result<[String: Any], Scripts.Failure>) -> Void) {
        #if DEBUG || BLURT_TEST_HOOKS
        if let r = Self.fixtureAnswer(args) {
            emit(["event": "personal_model_call", "args": args, "body": body ?? NSNull()])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { done(r) } }
            return
        }
        #endif
        Scripts.call("personal_model.py", args, stdin: body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }, timeout: timeout,
                     started: started) { r in MainActor.assumeIsolated { done(r) } }
    }

    func callCards(_ args: [String], done: @escaping @MainActor (Result<[String: Any], Scripts.Failure>) -> Void) { call(args, done: done) }

    /// `status`: what is on this Mac, and (not offline) what the service says.
    func ask(offline: Bool, then: (() -> Void)? = nil) {
        guard Self.enabled else { then?(); return }
        // the first run may have its packages installed (uv)
        call(["status"] + (offline ? ["--offline"] : []), timeout: 180) { [weak self] r in
            guard let self else { return }
            if Self.enabled {
                switch r {
                case .success(let o): self.take(o)
                case .failure(let f):
                    emit(["event": "personal_model", "action": "status_failed", "code": f.code])
                    if self.status == nil { self.unreadable = true }
                    self.keepGoing()        // a training nothing is known of yet is asked after again
                }
            }
            then?()
        }
    }

    private func take(_ o: [String: Any]) {
        guard var s = PersonalModel.Status(o) else { if status == nil { unreadable = true }; return }
        unreadable = false
        if s.service == nil { s.service = status?.service }
        let news = PersonalModel.news(from: status, to: s), before = screen
        if s != status { status = s }
        if let n = news { happened(n) }
        if visible, screen != before || screen == .start && sourcesRead && s.library.dictations != readDictations { loadForScreen() }
        keepGoing()
    }

    /// The next step of the training under way.
    func refresh() {
        guard Self.enabled, !refreshing else { return }
        refreshing = true
        poll()
        call(["refresh"], timeout: 1800, started: { p in DispatchQueue.main.async { MainActor.assumeIsolated { self.process = p; if !Self.enabled { p.terminate() } } } }) { [weak self] r in
            guard let self else { return }
            self.refreshing = false
            self.process = nil
            if let next = self.afterRefresh { self.afterRefresh = nil; return next() }
            guard Self.enabled else { return }
            switch r {
            case .success(let o):
                self.trouble = nil
                self.take(o)
            case .failure(let f):
                emit(["event": "personal_model", "action": "refresh_failed", "code": f.code])
                if f.code != "busy" { self.trouble = f.code }
                self.ask(offline: true)         // how far it came
            }
        }
    }

    /// Once a minute while a training is under way; not for one that failed or that the service won't take.
    private func keepGoing() {
        let going: Bool = {
            guard status != nil else { return Self.underWay }       // the script didn't answer yet
            if case .running = screen, !packing { return true }
            return false
        }()
        if going, minute == nil {
            minute = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                // where it stood comes first when that isn't known: what changes after it is news
                MainActor.assumeIsolated { self?.status == nil ? self?.resume() : self?.refresh() }
            }
        } else if !going {
            minute?.invalidate()
            minute = nil
        }
        poll()
    }

    /// The bytes sent so far, for the page.
    private func poll() {
        guard visible, !polling, refreshing, status?.job?.sending == true else { return }
        polling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard self.visible, self.refreshing, Self.enabled else { self.polling = false; return }
                self.ask(offline: true) { [weak self] in self?.polling = false; self?.poll() }
            }
        }
    }

    // MARK: the dictations

    func loadSources() {
        guard !readingSources else { return }
        readingSources = true
        call(["sources"], timeout: 120) { [weak self] r in
            self?.readingSources = false
            guard let self else { return }
            guard case .success(let o) = r else {
                self.sourcesFailed = true
                return
            }
            let apps = PersonalModel.sources(o)
            // nothing is chosen until the user does; what is gone meanwhile isn't any more
            self.chosen.formIntersection(apps.flatMap { $0.takes.map(\.id) })
            self.sourcesFailed = false
            self.readDictations = self.status?.library.dictations ?? -1
            self.mostMinutes = (o["most_minutes"] as? NSNumber)?.doubleValue ?? 0
            self.apps = apps
            self.sourcesRead = true
        }
    }

    nonisolated static var remembered: [String] { Config.shared[PersonalModel.appsKey] as? [String] ?? [] }

    /// The sheet's Done.
    func choose(_ ids: Set<String>) {
        chosen = ids
        let apps = PersonalModel.remember(self.apps, chosen: ids, before: Self.remembered)
        Config.shared.set(PersonalModel.appsKey, apps.isEmpty ? nil : apps)
        emit(["event": "personal_model", "action": "choose", "takes": ids.count, "apps": apps.count])
    }

    // MARK: start, cancel, try again

    func start(email: String, llm: Bool, words: Bool) {
        guard !packing, status?.job == nil else { return }
        packing = true
        problem = nil
        trouble = nil
        focus = nil
        emit(["event": "personal_model", "action": "start", "takes": chosen.count, "llm": llm, "words": words, "email": !email.isEmpty])
        call(["start"], ["takes": Array(chosen).sorted(), "cards": true, "words": words, "email": email, "llm": llm, "lang": Self.lang], timeout: 1800,
             started: { p in DispatchQueue.main.async { MainActor.assumeIsolated { self.packer = p; if !self.packing { p.terminate() } } } }) { [weak self] r in
            guard let self else { return }
            self.packer = nil
            guard Self.enabled else { self.packing = false; return }        // turned off meanwhile
            switch r {
            case .success:
                self.downloadBase()         // the finished model is made from it: it comes down meanwhile
                self.ask(offline: true) { [weak self] in
                    self?.packing = false
                    self?.again = false
                    self?.refresh()
                    self?.keepGoing()
                }
            case .failure(let f):
                self.packing = false
                self.problem = PersonalModelText.action(f.code)
                emit(["event": "personal_model", "action": "start_failed", "code": f.code])
            }
        }
    }

    nonisolated static var lang: String { Loc.isChinese ? "zh" : "en" }

    /// Cancel Training, and Try Again on one that failed: its files and the server's copy go, the choice stays.
    func dropTraining(_ w: Work) {
        guard work == nil else { return }
        work = w
        problem = nil
        if chosen.isEmpty { chosen = Self.takesOfTraining() }       // the app was opened again since: what that training held
        let go = { [weak self] in
            guard let self else { return }
            self.call(["delete", "job"]) { [weak self] r in
                guard let self else { return }
                self.work = nil
                if case .failure(let f) = r, f.code != "not_found" {
                    self.problem = PersonalModelText.action(f.code)
                    return self.keepGoing()
                }
                self.trouble = nil
                self.again = true
                self.sourcesRead = false
                self.ask(offline: true) { [weak self] in self?.ask(offline: false) }
            }
        }
        // a refresh still sending would write the job back as it goes: it ends first
        if refreshing { afterRefresh = go; process?.terminate() } else { go() }
    }

    /// The dictations the training under way was made from (its cards aside).
    private static func takesOfTraining() -> Set<String> {
        guard let d = try? Data(contentsOf: root.appendingPathComponent("job/takes.json")),
              let a = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
        return Set(a.compactMap { $0["id"] as? String }.filter { !$0.hasPrefix("card-") })
    }

    // MARK: the sentences to check

    func openReview() {
        call(["review"]) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let o):
                self.review.load((o["items"] as? [[String: Any]] ?? []).compactMap(PersonalModel.ReviewItem.init))
                self.focus = .review
            case .failure(let f):
                self.problem = PersonalModelText.action(f.code)
                self.refresh()
            }
        }
    }

    func submit(_ answers: [[String: Any]], done: @escaping (Bool) -> Void) {
        call(["answer"], ["answers": answers], timeout: 120) { [weak self] r in
            guard let self else { return }
            if case .failure(let f) = r, f.code != "wrong_state" {
                emit(["event": "personal_model", "action": "answer_failed", "code": f.code])
                return done(false)
            }
            emit(["event": "personal_model", "action": "answered", "answers": answers.count])
            done(true)
            self.focus = nil
            self.ask(offline: true) { [weak self] in self?.refresh() }
        }
    }

    // MARK: a finished model

    func loadCases(_ id: String) {
        guard cases[id] == nil else { return }
        call(["cases", id]) { [weak self] r in
            guard case .success(let o) = r else { return }
            self?.cases[id] = (o["cases"] as? [[String: Any]] ?? []).compactMap(PersonalModel.Case.init)
        }
    }

    /// nil: the stock model. A model taken apart earlier is put together again first, which takes a while.
    func use(_ id: String?) {
        guard work == nil else { return }
        work = id.map(Work.use) ?? .stock
        problem = nil
        call(["use"] + (id.map { [$0] } ?? ["--stock"]), timeout: 600) { [weak self] r in
            guard let self else { return }
            self.work = nil
            switch r {
            case .success:
                emit(["event": "personal_model", "action": "use", "id": id ?? NSNull()])
                self.applyModel()
            case .failure(let f): self.problem = PersonalModelText.action(f.code)
            }
            self.ask(offline: true)
        }
    }

    /// Dictation reads its settings and models again (as after a choice in Settings: DictationModels.save, load), and the
    /// speech server, when this Mac keeps one warm, loads the model now instead of at the next key press.
    private func applyModel() {
        Dictation.shared.apply()
        Dictation.shared.prewarm("personal_model")       // reads the models first
    }

    func delete(_ id: String) {
        guard work == nil else { return }
        work = .delete(id)
        problem = nil
        let active = status?.active?.id == id
        call(["delete", id]) { [weak self] r in
            guard let self else { return }
            self.work = nil
            if case .failure(let f) = r { self.problem = PersonalModelText.action(f.code) }
            else if active { self.applyModel() }
            self.ask(offline: true)
        }
    }

    func deleteAll() {
        guard work == nil else { return }
        work = .deleteAll
        problem = nil
        let active = status?.active != nil
        let go = { [weak self] in
            guard let self else { return }
            self.call(["delete-all"], timeout: 120) { [weak self] r in
                guard let self else { return }
                self.work = nil
                if case .failure(let f) = r { self.problem = PersonalModelText.action(f.code); return self.keepGoing() }
                emit(["event": "personal_model", "action": "delete_all"])
                if active { self.applyModel() }
                self.again = false
                self.trouble = nil
                self.chosen = []
                self.cases = [:]
                self.sourcesRead = false
                Config.shared.set(PersonalModel.appsKey, nil)
                self.ask(offline: true) { [weak self] in self?.ask(offline: false) }
            }
        }
        if refreshing { afterRefresh = go; process?.terminate() } else { go() }
    }

    /// There is something of the feature's on this Mac, or with the service.
    var hasData: Bool {
        guard let s = status else { return false }
        return s.library.cards > 0 || s.library.setMinutes > 0 || s.job != nil || !s.models.isEmpty
    }

    func showInFinder(_ id: String) {
        NSWorkspace.shared.activateFileViewerSelecting([Self.root.appendingPathComponent("models/\(id)")])
    }

    /// The stock model the finished one is made from isn't here: the one download manager fetches it.
    func downloadBase() {
        guard let b = status?.base, !b.installed else { return }
        ModelDownloads.shared.download([.init(id: b.id, kind: .dictation, name: b.name, sizeMB: b.sizeMB)], via: "personal_model")
    }

    /// The question's yes.
    func answer(_ q: Question) {
        switch q {
        case .cancelTraining: dropTraining(.cancel)
        case .delete(let id): delete(id)
        case .deleteAll: deleteAll()
        }
    }

    // MARK: news

    private func happened(_ n: PersonalModel.News) {
        emit(["event": "personal_model_news", "news": "\(n)"])
        if case .review = n {} else { again = false; sourcesRead = false; if focus == .review { focus = nil } }
        announce(n)
    }

    private func announce(_ n: PersonalModel.News) {
        if visible, NSApp.isActive, MainWindowController.shared.window?.isKeyWindow == true { return }       // the page says it
        // nothing over a recording: once it is done
        if appDelegate?.rec != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in MainActor.assumeIsolated { self?.announce(n) } }
            return
        }
        let (text, action): (String, String) = {
            switch n {
            case .review(let k): return (TP("dictation.personal.news.review", k), T("dictation.personal.news.check"))
            case .ready: return (T("dictation.personal.news.ready"), T("dictation.history.show"))
            case .noGain: return (T("dictation.personal.news.no_gain"), T("dictation.history.show"))
            case .failed: return (T("dictation.personal.news.failed"), T("dictation.history.show"))
            }
        }()
        JobNotifier.shared.postResult(text, open: Self.notificationID) {
            var t = Island.Toast(text: text, actionTitle: action) { MainActor.assumeIsolated { PersonalModelStore.shared.openPage() } }
            t.passive = true
            t.key = Self.notificationID
            island.toast(t)
        }
    }

    // MARK: the keyboard of the two focused views

    private func focusChanged(_ was: Focus?) {
        if was == .cards { cards.leave() }
        if was == .review { review.leave() }
        audio.stop()
        if focus == .cards { cards.enter() }
        // the keys are the view's own until Tab moves them to a button
        if focus != nil { MainWindowController.shared.window?.makeFirstResponder(nil) }
        if was == .cards { ask(offline: true) }
    }

    private func startKeys() {
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let mine = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.visible, self.focus != nil, self.question == nil, self.sheet == nil,
                      let w = MainWindowController.shared.window, e.window === w, w.attachedSheet == nil else { return false }
                return self.key(e, in: w)
            }
            return mine ? nil : e
        }
    }

    #if DEBUG || BLURT_TEST_HOOKS
    static var testFullKeyboard: Bool?
    private static var fullKeyboard: Bool { testFullKeyboard ?? NSApp.isFullKeyboardAccessEnabled }
    #else
    private static var fullKeyboard: Bool { NSApp.isFullKeyboardAccessEnabled }
    #endif
    /// Space, ↩, Tab, the arrows: what a control with the keyboard uses itself
    private static let controlKeys: Set<UInt16> = [49, 36, 76, 48, 123, 124, 125, 126]

    /// true: the key was one of ours.
    func key(_ e: NSEvent, in w: NSWindow) -> Bool {
        let editing = w.firstResponder as? NSTextView
        if editing?.hasMarkedText() == true { return false }        // the input method's
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
        guard let focus, focus == .review || editing == nil && mods.isEmpty else { return false }
        let mine = focus == .cards ? cards.owns(code: e.keyCode)
            : review.owns(code: e.keyCode, ch: ch, command: mods == .command, plain: mods.isEmpty, editing: editing != nil)
        guard mine else { return false }
        let onControl = editing == nil && (w.firstResponder is SegmentsView || Self.fullKeyboard && w.firstResponder !== w)
        switch PersonalModel.keyUse(movesOn: (focus == .cards ? [123, 124] : [125, 126]).contains(e.keyCode),
                                    control: mods.isEmpty && Self.controlKeys.contains(e.keyCode), repeating: e.isARepeat, onControl: onControl) {
        case .pass: return false
        case .swallow: return true
        case .act: focus == .cards ? cards.key(code: e.keyCode) : review.key(code: e.keyCode, ch: ch, command: mods == .command, editing: editing != nil)
        }
        return true
    }
}

/// The dictation key goes to whichever of the Dictation page's tabs wants it: the Lab's recorder, the speaking cards.
@MainActor
final class DictationKeySinks: DictationLabSink {
    private let sinks: [DictationLabSink]
    private var down: DictationLabSink?
    init(_ s: [DictationLabSink]) { sinks = s }
    var wantsKey: Bool { sinks.contains { $0.wantsKey } }
    func keyStart() { down = sinks.first { $0.wantsKey }; down?.keyStart() }
    func keyStop() { (down ?? sinks.first { $0.wantsKey })?.keyStop(); down = nil }
    func keyCancel() { (down ?? sinks.first { $0.wantsKey })?.keyCancel(); down = nil }
}

/// One recording, or a stretch of one, played at a time. A test build makes no sound.
@MainActor
final class PersonalAudio: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playing: String?
    private var player: AVAudioPlayer?
    private var end: DispatchWorkItem?
    private var finished: (() -> Void)?

    func toggle(_ id: String, _ url: URL, from: Double = 0, to: Double? = nil) {
        if playing == id { stop() } else { play(id, url, from: from, to: to) }
    }

    /// `finished`: it played to its end (not stopped, not replaced by another).
    func play(_ id: String, _ url: URL, from: Double = 0, to: Double? = nil, finished done: (() -> Void)? = nil) {
        stop()
        finished = done
        // a breath before and after a stretch, so its first and last sounds aren't cut
        let a = max(0, from - 0.15), b = to.map { $0 + 0.2 }
        if DictationInsert.testMode {
            emit(["event": "personal_model_play", "id": id, "file": url.lastPathComponent, "from": a, "to": b ?? NSNull(),
                  "exists": FileManager.default.fileExists(atPath: url.path)])
        } else {
            guard let p = try? AVAudioPlayer(contentsOf: url) else { return NSSound.beep() }
            p.delegate = self
            p.currentTime = a
            p.play()
            player = p
        }
        playing = id
        if let s = b.map({ $0 - a }) ?? (player == nil ? 1 : nil), s > 0 {
            let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.ended() } }
            end = w
            DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
        }
    }

    private func ended() {
        let f = finished
        stop()
        f?()
    }

    func stop() {
        finished = nil
        end?.cancel()
        end = nil
        player?.stop()
        player = nil
        if playing != nil { playing = nil }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully: Bool) {
        let id = ObjectIdentifier(p)
        DispatchQueue.main.async { MainActor.assumeIsolated { if self.player.map(ObjectIdentifier.init) == id { self.ended() } } }
    }
}

// MARK: - tests

#if DEBUG || BLURT_TEST_HOOKS
extension PersonalModelStore {
    /// BLURT_TEST_PERSONAL_DIR: a folder of fixtures, one folder per state (`dictation personal fixture NAME`). Every
    /// script call is then answered from <NAME>/<command>.json (status.json, sources.json, cards.json, review.json,
    /// cases.json; others: {"ok": true}) — no process, no network.
    private static var fixtureName: String?
    private static var fixtures: URL? {
        ProcessInfo.processInfo.environment["BLURT_TEST_PERSONAL_DIR"].map { URL(fileURLWithPath: $0) }
    }

    fileprivate static func fixtureAnswer(_ args: [String]) -> Result<[String: Any], Scripts.Failure>? {
        guard let dir = fixtures else { return nil }
        let cmd = args.first ?? "", name = cmd == "refresh" ? "status" : cmd
        guard let n = fixtureName, let d = try? Data(contentsOf: dir.appendingPathComponent("\(n)/\(name).json")),
              let o = Scripts.json(d) else { return .success(["ok": true]) }
        if o["ok"] as? Bool == true { return .success(o) }
        return .failure(.init(code: o["code"] as? String ?? "failed", message: "fixture"))
    }

    /// `dictation personal …`:
    ///   fixture NAME            the page on that folder's answers, from the start
    ///   cards [N]|recording SECONDS|stop|group|all|problem   the speaking cards at card N; a take as if under way (no microphone)
    ///   review [N]              the sentences to check at sentence N      type TEXT   into its field
    ///   key space|return|1…3|r|left|right|up|down|tab|skip|esc   a key, as the window gets it
    ///                           (realkey: the same through the app's event queue, so the window has to be key; keyrepeat: held down)
    ///   resign                  as if another app came to the front
    ///   choose [APP ID…]|expand APP|full TAKE|check APP|last   the sheet of dictations: these
    ///                           apps chosen · one open · a whole text · a group's box · last time's apps     words   the start sheet's list of Words
    ///   remember APP…           as if those were chosen last time
    ///   on|off                  the setting's switch · rest   Skip the Rest · fka on|off|-   Full Keyboard Access · speakers on|off|-   as if the
    ///                           sound came out of the Mac's own speakers (the check doesn't play by itself) · select N   a click on an answer
    ///   tabs                    the page's tabs get the keyboard
    ///   start [nollm] · refresh   the sheet's Start Training; the minute's refresh now
    ///   sheet start|none · again · all (every case) · ask cancel|delete|deleteall · answer yes|no · packing on|off
    ///   trouble CODE|- · problem CODE|-   · news (what the last change would say, on the island) · state
    static func testCommand(_ arg: String) {
        let a = arg.split(separator: " ").map(String.init), v = a.count > 1 ? a[1] : "", s = shared
        switch a.first ?? "state" {
        case "fixture":
            fixtureName = v
            s.audio.stop()
            s.cards.test(["reset"]); s.sourcesFailed = false; s.readDictations = -1
            Config.shared.set(PersonalModel.appsKey, nil)
            s.status = nil; s.unreadable = false; s.packing = false; s.again = false; s.trouble = nil; s.problem = nil; s.work = nil
            s.apps = []; s.sourcesRead = false; s.chosen = []; s.cases = [:]; s.focus = nil; s.sheet = nil; s.question = nil
            s.on = enabled
            s.didHide()
            s.openPage()
            s.didShow()
        case "open": s.openPage()
        case "cards":
            s.focus = .cards
            s.cards.test(Array(a.dropFirst()))
        case "review":
            if s.focus != .review { s.openReview() }
            if let n = Int(v) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { s.review.test(n) } }
        case "type": s.review.text = a.dropFirst().joined(separator: " "); s.review.writing = true
        case "resign": NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)      // ⌘Tab
        case "key", "realkey", "keyrepeat":
            let codes: [String: (UInt16, String, NSEvent.ModifierFlags)] = [
                "space": (49, " ", []), "return": (36, "\r", []), "1": (18, "1", []), "2": (19, "2", []), "3": (20, "3", []), "r": (15, "r", []),
                "left": (123, "", []), "right": (124, "", []), "up": (126, "", []), "down": (125, "", []), "skip": (51, "\u{7f}", .command), "tab": (48, "\t", []),
                "esc": (53, "\u{1b}", [])]
            guard let k = codes[v], let w = MainWindowController.shared.window,
                  let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: k.2, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: w.windowNumber, context: nil, characters: k.1, charactersIgnoringModifiers: k.1,
                                           isARepeat: a[0] == "keyrepeat", keyCode: k.0) else { break }
            if a[0] == "realkey" { NSApp.postEvent(e, atStart: false) } else { emit(["event": "personal_model_key", "key": v, "mine": s.key(e, in: w)]) }
        case "choose":
            if a.count > 1 { s.choose(PersonalModel.chosen(s.apps, remembered: Array(a.dropFirst()))) }
            s.sheet = .choose
        case "pick": s.choose(PersonalModel.chosen(s.apps, remembered: Array(a.dropFirst())))       // chosen, without the sheet
        case "remember": Config.shared.set(PersonalModel.appsKey, Array(a.dropFirst()))             // the apps chosen whole last time
        case "expand", "full", "last", "check": NotificationCenter.default.post(name: PersonalChooseSheet.testExpand, object: a.joined(separator: " "))
        case "words", "nollm": NotificationCenter.default.post(name: PersonalChooseSheet.testExpand, object: a[0])
        case "sheet": s.sheet = Sheet(rawValue: v)
        case "again": s.again = true; s.loadForScreen()
        case "all": NotificationCenter.default.post(name: PersonalModelPage.testAll, object: nil)
        case "ask":
            s.question = v == "cancel" ? .cancelTraining : v == "deleteall" ? .deleteAll : s.status?.models.first.map { .delete($0.id) }
        case "rest": s.review.skipRest()
        case "tabs":                                                  // the page's tabs get the keyboard
            func find(_ v: NSView) -> SegmentsView? { (v as? SegmentsView) ?? v.subviews.lazy.compactMap(find).first }
            if let w = MainWindowController.shared.window, let t = w.contentView.flatMap(find) { w.makeFirstResponder(t) }
        case "speakers": PersonalReviewModel.testAloud = v == "-" ? nil : v == "on"
        case "select": s.review.choose(Int(v) ?? 0)                  // a click on an answer
        case "fka": testFullKeyboard = v == "-" ? nil : v == "on"     // Full Keyboard Access as if on or off
        case "answer":
            let q = s.question
            s.question = nil
            if v == "yes", let q { s.answer(q) }
        case "on", "off": s.setOn(a[0] == "on")                       // the setting's switch
        case "start": s.start(email: "", llm: v != "nollm", words: v != "nowords")          // the sheet's Start Training
        case "refresh": s.refresh()
        case "packing": s.packing = v == "on"
        case "trouble": s.trouble = v == "-" ? nil : v
        case "problem": s.problem = v == "-" ? nil : PersonalModelText.action(v)
        case "news":
            let n: PersonalModel.News = v == "review" ? .review(18) : v == "failed" ? .failed("internal") : v == "no_gain" ? .noGain("x") : .ready("x")
            let was = s.visible
            s.visible = false
            s.announce(n)
            s.visible = was
        default: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            MainActor.assumeIsolated {
                emit(["event": "personal_model_state", "on": s.on, "sources": s.sourcesRead, "screen": "\(s.screen)", "visible": s.visible,
                      "focus": s.focus.map { "\($0)" } ?? NSNull(), "sheet": s.sheet?.rawValue ?? NSNull(), "chosen": s.chosen.count,
                      "total": s.tally.total, "enough": s.tally.enough, "card": s.cards.index, "card_phase": "\(s.cards.phase)",
                      "cards_recorded": s.cards.cards.filter { $0.seconds != nil }.count, "wants_key": s.cards.wantsKey, "problem": (s.problem ?? s.cards.problem).map { $0 as Any } ?? NSNull(),
                      "sentence": s.review.index, "chosen_answer": s.review.chosen ?? -1, "heard": s.review.heard, "summing": s.review.summing, "answers": s.review.answers.count,
                      "remembered": Self.remembered, "packing": s.packing,
                      "timer": s.minute != nil, "refreshing": s.refreshing])
            }
        }
    }
}
#endif
