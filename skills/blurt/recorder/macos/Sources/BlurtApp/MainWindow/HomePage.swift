// Home (docs/design/capabilities.md §5.5): the main window's first page. Top to bottom:
//
//   the search      one field for everything the page can list — dictations, cards, text from the screen, recordings and
//                   items (⌘F, /, or just typing) — whatever their age; the rows under it are the results while it holds
//                   a word.
//   the shortcuts   one row, each with its name; a click does what the key does.
//   a line          for each thing that stops a feature (a key another app has, a permission, no speech model), with the
//                   button that fixes it. Only that: no offers, no set-up reminders, no switches (Settings → General).
//   recent          one timeline of what was made with the features that are on (BlurtCore HomeFeed): dictations, cards,
//                   text from the screen (⌥C / ⌥T), recordings with their state (BlurtCore Recordings, RecordingViews),
//                   items, newest first under their days. Nothing made yet: the key to press.
//
// The facts are read from where the rest of the app reads them (SpeechSetup.menuRow as the menu-bar menu,
// HotkeyCenter's states, AgentHub's check, PhoneStatus), never checked a second way here.
//
// The keyboard (HomeKeyView is the page's first responder; BlurtCore HomeFeed.Walk decides where a key goes):
//   ↑ ↓      down the page, line by line (the newest row first); ← → along the shortcuts
//   Tab ⇧Tab every shortcut and fix, the timeline as one stop, the links
//   ↩ Space  the stop's action — in the timeline ↩ is the row's main action (a dictation, a card or a screen text is
//            copied, an item opens) and ⌘C copies
//   Esc      lets go of the selection; in the field, empties it
//   a letter goes to the search
//
// Test commands (`home …` on the shell channel): state | show | toggle <capability> | key <down|up|left|right|tab|
// backtab|return|space|esc|copy> | point <stop>|off | select <stop> | act <entry id> | scroll <y> | focus [off] | press <key> |
// search [words] | trouble <capability>|none. Each ends with a `home_state` event.
import AppKit
import Combine
import SwiftUI
import BlurtCore

final class HomePage: FullPage {
    let model: HomeModel = MainActor.assumeIsolated { HomeModel() }
    lazy var viewController: NSViewController = MainActor.assumeIsolated { HomeViewController(model: model) }

    func didShow() { MainActor.assumeIsolated { model.didShow() } }
    func didHide() { MainActor.assumeIsolated { model.didHide() } }

    /// `home …` (SnapApp.testCommand).
    static func testCommand(_ arg: String) {
        MainActor.assumeIsolated {
            guard let p = MainWindowController.shared.fullPage(.home) as? HomePage else { return }
            let a = arg.split(separator: " ", maxSplits: 1).map(String.init)
            let rest = a.count > 1 ? a[1] : ""
            let m = p.model
            switch a.first ?? "state" {
            case "show": MainWindowController.shared.showHome()
            case "toggle": if let c = Capability(rawValue: rest) { SettingsFeatures.shared.set(c, on: !c.isOn) }
            case "search": m.query = rest; m.searchNow()
            case "trouble": m.testTrouble = Capability(rawValue: rest)       // a taken key's line (screenshots)
            case "key": m.testKey(rest)
            case "point": m.pointed = rest == "off" || rest.isEmpty ? nil : HomeModel.stop(named: rest)
            case "select": m.select(HomeModel.stop(named: rest), keyboard: false)
            case "act": m.primary(rest)
            case "press":           // press K: a real key event through the window (menus first, then its first responder)
                let codes: [String: (UInt16, NSEvent.ModifierFlags, String)] = [
                    "down": (125, [], ""), "up": (126, [], ""), "left": (123, [], ""), "right": (124, [], ""), "tab": (48, [], "\t"),
                    "backtab": (48, [.shift], "\t"), "return": (36, [], "\r"), "space": (49, [], " "), "esc": (53, [], "\u{1b}"),
                    "copy": (8, [.command], "c")]
                if let (code, flags, chars) = codes[rest], let w = m.keyView?.window,
                   let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                            isARepeat: false, keyCode: code) {
                    // ⌘C is Edit ▸ Copy: its action goes down the key window's responders; a scratch app that isn't
                    // in front has no key window, so the same action is tried on this window's responders
                    var menu = false
                    if flags.contains(.command) {
                        menu = w.isKeyWindow ? (NSApp.mainMenu?.performKeyEquivalent(with: e) ?? false)
                            : (w.firstResponder?.tryToPerform(#selector(NSText.copy(_:)), with: nil) ?? false)
                    }
                    if !menu { w.sendEvent(e) }
                    emit(["event": "home_press", "key": rest, "menu": menu, "first_responder": w.firstResponder.map { String(describing: type(of: $0)) } ?? ""])
                }
            case "focus": m.focused = rest != "off"          // as if the window were key with the keyboard on the page (screenshots)
            case "scroll":          // scroll Y: the column scrolled to Y points from its top (screenshots)
                if let v = m.keyView, let sv = HomeKeyView.scrollView(in: v), let doc = sv.documentView, let y = Double(rest) {
                    // (the column starts under the toolbar: the scroll view's top inset)
                    let inset = sv.contentInsets.top
                    let top = max(-inset, min(CGFloat(y) - inset, doc.bounds.height - sv.contentView.bounds.height))
                    sv.contentView.scroll(to: NSPoint(x: 0, y: doc.isFlipped ? top : doc.bounds.height - sv.contentView.bounds.height - top))
                    sv.reflectScrolledClipView(sv.contentView)
                }
            default: break
            }
            m.refresh()
            emit(m.state)
        }
    }
}

// MARK: - what the page shows

/// One shortcut in the row: "⌥A" → ["⌥", "A"], and what it is called.
struct HomeKey: Equatable, Identifiable {
    /// "dictation", or the action's id
    let id: String
    var caps: [String]
    var name: String
    var tone = KeyTone.plain
    /// what it does in a sentence, or why it can't now (the tooltip)
    var tip = ""
    /// the key is there but what it does can't run yet (⌥T without a model to translate with; a key another app has)
    var dim = false
}

/// What stands in a feature's way: the words, and the one button that fixes it.
struct HomeTrouble: Equatable, Identifiable {
    let capability: Capability
    var text = ""
    var fix = ""
    /// what the button does (HomeModel.fix)
    var fixKind = ""
    /// nothing is wrong, it only isn't ready yet (the speech model is on its way): said quietly
    var quiet = false
    /// more about it (a taken key: by what), as the line's tooltip
    var tip: String?

    var id: String { capability.rawValue }
}

@MainActor
final class HomeModel: ObservableObject {
    @Published private(set) var keys: [HomeKey] = []
    @Published private(set) var troubles: [HomeTrouble] = []
    /// what the search field holds
    @Published var query = "" { didSet { if query != oldValue { searchChanged() } } }
    /// what the timeline answers: `query`, a moment after the last keystroke (PageSearch.wait) — its results while it holds
    /// a word
    @Published private(set) var search = PageSearch("")
    var searching: Bool { !search.isEmpty }
    private var searchDue: DispatchWorkItem?
    /// what the dictations and the screen texts say, as the search reads them
    private var saidTexts = SearchedTexts(), screenSearched = SearchedTexts()
    @Published private(set) var feed = HomeFeed.Feed()
    @Published private(set) var days: [HomeFeed.Day] = []
    /// where the keyboard is; a timeline row here is the selection (a click selects too)
    @Published private(set) var cursor: HomeFeed.Stop?
    /// the cursor was moved with the keyboard: rows, switches and links show the focus ring
    @Published private(set) var keyboard = false
    /// the page has the keyboard (its key view is the first responder of the key window)
    @Published var focused = false
    /// what the pointer is over (cards and timeline rows report it; tests set it: `home point …`)
    @Published var pointed: HomeFeed.Stop?
    /// the timeline row just copied: its button shows the check for 1.2 s
    @Published private(set) var copied: String?
    /// a stop to bring into view (the keyboard moved there); `seq` so the same stop can be asked for twice
    @Published private(set) var reveal: (stop: HomeFeed.Stop, seq: Int)?

    private(set) var dictations: [String: DictationEntry] = [:]
    private(set) var shots: [String: Shot] = [:]
    private(set) var items: [String: ItemRow] = [:]
    /// the recordings on the timeline, by folder
    private(set) var recordings: [String: Recordings.Row] = [:]
    private(set) var screenTexts: [String: ScreenTextEntry] = [:]
    /// dictations that weren't recognised, recording kept (DictationRetry.onHome): the row offers Retry
    private(set) var failed: Set<String> = []
    /// a failed row whose Retry is running: "Recognizing…" until the history has its text
    @Published private(set) var retrying: Set<String> = []

    /// a coding agent can take a recording (AgentHub's cached check; nil: not known yet — nothing is claimed): what a
    /// recording's row offers, Organize or Set Up an Agent…
    private(set) var recAgent: Bool?
    var testTrouble: Capability?
    private var shown = false
    private var timer: Timer?
    private var watching = false
    private var bag = Set<AnyCancellable>()
    private var indexVersion = -1
    private var feedDue = false
    weak var keyView: NSView?
    weak var field: HomeSearchField?

    // MARK: life

    /// The page came on show: everything is read again, and it follows what changes while it shows.
    func didShow() {
        shown = true
        watch()
        DictationModels.shared.loadIfNeeded()
        checkAgent()
        refresh()
        timer?.invalidate()
        // what has no notification of its own (the key's permission, the index): looked at every 2 s while the page
        // shows; nothing runs while it is hidden
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func didHide() {
        shown = false
        timer?.invalidate()
        timer = nil
        pointed = nil
    }

    private func watch() {
        guard !watching else { return }
        watching = true
        let nc = NotificationCenter.default
        let facts: [Notification.Name] = [Capability.didChange, HotkeyCenter.didChange, Dictation.settingsChanged, Dictation.translateConfigChanged,
                                          RemoteServer.statusChanged, RemoteServer.devicesChanged]
        for n in facts {
            // (a switch changes what the timeline lists; the others only the lines over it)
            let feed = n == Capability.didChange
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.changed(feed: feed) } }
        }
        let made: [Notification.Name] = [DictationHistory.changed, .blurtCardsChanged, .blurtTakenChanged, .blurtJobsChanged,
                                         .blurtScreenTextChanged]
        for n in made { nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.changed(feed: true) } } }
        // the speech model, its download and the permissions are observable objects: their changes redraw the lines
        DictationModels.shared.objectWillChange.sink { [weak self] _ in self?.changed(feed: false) }.store(in: &bag)
        ModelDownloads.shared.objectWillChange.sink { [weak self] _ in self?.changed(feed: false) }.store(in: &bag)
        PermissionGuide.shared.objectWillChange.sink { [weak self] _ in self?.changed(feed: false) }.store(in: &bag)
    }

    /// Something changed: read again on the next turn of the run loop (once for a burst), only while on show.
    private func changed(feed: Bool) {
        guard shown else { return }
        if feed { feedDue = true }
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshQueued = false
                guard self.shown else { return }
                if self.feedDue { self.refresh() } else { self.refreshFacts() }
            }
        }
    }
    private var refreshQueued = false

    private func tick() {
        guard shown else { return }
        let v = Capability.recording.isOn ? MainWindowController.shared.model.reader?.dataVersion ?? 0 : 0
        if v != indexVersion { refresh() } else { refreshFacts() }
    }

    /// Everything: the timeline, then the shortcuts and what stands in their way.
    func refresh() {
        feedDue = false
        reloadFeed()
        refreshFacts()
    }

    /// The shortcuts and what stands in their way (cheap: no file is read).
    func refreshFacts() {
        let on = Capability.allCases.filter(\.isOn)
        let t = on.compactMap(trouble)
        if t != troubles { troubles = t }
        let k = on.flatMap(keys)
        if k != keys { keys = k }
        keepCursor()
    }

    private func searchChanged() {
        searchDue?.cancel()
        let wait = PageSearch(query).wait
        guard wait > 0 else { return searchNow() }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.searchNow() } }
        searchDue = w
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: w)
    }

    /// The results for what the field holds, without waiting for more of it.
    func searchNow() {
        searchDue?.cancel()
        searchDue = nil
        let s = PageSearch(query)
        guard s != search else { return }
        search = s
        reloadFeed()
        cursor = nil
        keepCursor()
        emit(["event": "home_search", "query": query, "shown": feed.entries.count])
    }

    // MARK: the shortcuts

    private func keys(_ c: Capability) -> [HomeKey] {
        func key(_ a: HotAction, _ name: String, unavailable: String? = nil) -> HomeKey? {
            let label = hk(a)
            guard !label.isEmpty else { return nil }
            let taken = !HotkeySettings.solo && Hotkeys.shared.state(a).isConflict
            return HomeKey(id: a.rawValue, caps: KeyCaps.split(label), name: T(name), tone: KeyTone.of(a),
                           tip: taken ? Hotkeys.shared.state(a).text : unavailable ?? KeyboardKey.of(a)?.what ?? a.title, dim: taken || unavailable != nil)
        }
        switch c {
        case .dictation:
            return [HomeKey(id: "dictation", caps: Dictation.keyCaps, name: T("home.key.dictation"), tone: .mint, tip: T("feature.dictation.what", Dictation.keyShort(Dictation.key)),
                            dim: troubles.contains { $0.capability == .dictation })]
        case .cards: return [key(.snap, "home.key.snap"), key(.voice, "home.key.voice")].compactMap { $0 }
        case .screenText:
            // copying needs nothing; translating needs a model (ScreenTextCopy.needsModel: no cloud model and no local one)
            return [key(.text, "home.key.text"), key(.translateText, "home.key.translate", unavailable: ScreenTextCopy.canTranslate ? nil : Loc.t("capture.text.translate_needs_model", table: "Capture"))].compactMap { $0 }
        case .recording: return [key(.toggleRecord, "home.key.record")].compactMap { $0 }
        case .phone: return []
        }
    }

    /// A click on a shortcut: what the key does (dictation types where the cursor is: its page, which says how).
    func press(_ id: String) {
        emit(["event": "home", "action": "press", "id": id])
        let w = MainWindowController.shared
        switch HotAction(rawValue: id) {
        case .snap?: w.snap()
        case .voice?: VoiceInput.shared.toggle()
        case .text?: ScreenTextCopy.shared.hotkey(via: "home")
        case .translateText?: ScreenTextCopy.shared.hotkey(via: "home", translate: true)
        case .toggleRecord?: w.record()
        default: w.go(.dictation)
        }
    }

    // MARK: what stands in the way

    /// The shown keys that don't work (taken by another app or another Blurt, a macOS shortcut, set twice), with the
    /// way to Settings → Shortcuts.
    private func conflict(_ actions: [HotAction], _ c: Capability) -> HomeTrouble? {
        // (screenshots beside the user's own Blurt, which holds the real keys: as if this one were alone)
        let bad = testTrouble == c ? Array(actions.prefix(1)) : HotkeySettings.solo ? [] : actions.filter { Hotkeys.shared.state($0).isConflict }
        let labels = bad.map { hk($0) }.filter { !$0.isEmpty }
        guard let first = bad.first, !labels.isEmpty else { return nil }
        return HomeTrouble(capability: c, text: labels.count == 1 ? T("home.keys.taken", labels[0])
                               : T("home.keys.taken_many", labels.dropFirst().reduce(labels[0]) { T("home.keys.and", $0, $1) }),
                           fix: T("home.keys.change"), fixKind: "keys", tip: Hotkeys.shared.state(first).text)
    }

    private func trouble(_ c: Capability) -> HomeTrouble? {
        switch c {
        case .cards: return conflict([.snap, .voice], c)
        case .screenText: return conflict([.text, .translateText], c)
        case .recording: return conflict([.toggleRecord], c)
        case .phone:
            // paired, and this Mac can't be controlled (PhoneStatus: the page's own words)
            guard PhoneStatus.line != nil, PhoneStatus.needsAttention else { return nil }
            return HomeTrouble(capability: c, text: T("home.phone.needs_access"), fix: T("home.phone.look"), fixKind: "phone")
        case .dictation: break
        }
        let dm = DictationModels.shared
        // the menu-bar menu's first row, word for word the same decision (AppDelegate.menuNeedsUpdate)
        switch SpeechSetup.menuRow(enabled: true, deferred: Dictation.shared.deferredTo != nil,
                                   needsPermissions: Dictation.shared.needsSetup, ready: dm.dictationReady,
                                   readable: !dm.asrUnreadable, downloading: ModelDownloads.shared.active) {
        case .turnOn?:
            return HomeTrouble(capability: c, text: T("main.dictation.banner.permission"), fix: T("settings.perm.setup"), fixKind: "permission",
                               tip: T("dictation.menu.turn_on.tip", Dictation.keyInline))
        case .setUp?:
            return HomeTrouble(capability: c, text: T("dictation.menu.set_up.subtitle"), fix: T("dictation.menu.set_up"), fixKind: "speech")
        case .getModel?:
            let j = dm.offerJob
            return HomeTrouble(capability: c, text: T("main.dictation.banner.no_model"),
                               fix: j.map { T("dictation.toast.no_model.action_size", modelSize($0.sizeMB)) } ?? T("dictation.toast.no_model.settings"),
                               fixKind: j != nil ? "model" : "choose_model")
        case nil: break
        }
        // another copy of Blurt hears the key (menuRow says nothing then), with the Dictation page's way out
        if Dictation.shared.deferredTo != nil, !HotkeySettings.solo {
            let keys = HotkeySettings.shared, alone = keys.otherApps.isEmpty
            return HomeTrouble(capability: c, text: T("home.keys.taken", Dictation.keyShort.trimmingCharacters(in: .whitespaces)),
                               fix: alone ? T("home.keys.change")
                                   : Loc.t(keys.others.count > 1 ? "capture.keys.quit_others" : "capture.keys.quit_other", table: "Capture"),
                               fixKind: alone ? "dictation_settings" : "quit_other", tip: T("dictation.status.other_instance_key", Dictation.keyInline))
        }
        // its model is on its way: how far, quietly (the Dictation page's banner says the same)
        if case let .downloading(done, total) = DictationHistoryModel.pageStatus(enabled: true, needsSetup: false) {
            return HomeTrouble(capability: c, text: T("home.dictation.downloading", modelSize(done), modelSize(total)),
                               fix: T("dictation.toast.model_downloading.action"), fixKind: "download", quiet: true)
        }
        return nil
    }

    /// Is any coding agent usable (what Snapper.agentReady asks before handing cards over: AgentHub's cached check;
    /// tests: BLURT_TEST_AGENTS=none|ready, a stubbed process counts as ready)?
    private func checkAgent() {
        guard Capability.recording.isOn else { return }
        let env = ProcessInfo.processInfo.environment
        if env["BLURT_TEST_COMMANDS"] == "1", let t = env["BLURT_TEST_AGENTS"] { recAgent = t != "none"; return }
        if env["BLURT_TEST_PROCESS"] != nil { recAgent = true; return }
        let hub = AgentHub.shared
        hub.check(hub.order()) { [weak self] st in
            let ok = st.contains { $0.state.usable }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.recAgent = ok; self?.changed(feed: false) } }
        }
    }

    // MARK: the timeline

    static func cardKey(_ s: Shot) -> String { "\(s.batch?.dir.path ?? "")#\(s.n)" }

    private func reloadFeed() {
        // the search reads what each feature's own page reads, in words (PageSearch)
        let search = self.search, searching = self.searching
        var ds: [HomeFeed.Entry] = [], cs: [HomeFeed.Entry] = [], sts: [HomeFeed.Entry] = [], rs: [HomeFeed.Entry] = [], its: [HomeFeed.Entry] = []
        dictations = [:]; shots = [:]; items = [:]; screenTexts = [:]; failed = []; thumbs = [:]; recordings = [:]
        if Capability.dictation.isOn {
            // newest first: the timeline shows `HomeFeed.limit` rows at most, so no more dictations than that can be on
            // it (one more tells merge the list goes on). Every one of ~2,900 made a preview, and each Retry state
            // cleared went out to the views on its own: ~37 ms a visit (2026-12-12)
            var done = Set<String>()
            let all = DictationHistory.shared.load()
            for e in all {
                if ds.count > HomeFeed.limit { break }
                guard !searching || saidTexts.matches(e.id, [e.finalText, e.raw, AppNames.display(name: e.app, bundle: e.bundle)], search),
                      DictationRetry.onHome(e, audioKept: App.audioKept) else { continue }
                let isFailed = DictationRetry.failed(e)
                dictations[e.id] = e
                if isFailed { failed.insert(e.id) } else if retrying.contains(e.id) { done.insert(e.id) }
                ds.append(.init(kind: .dictation, key: e.id, time: e.time,
                                source: AppNames.display(name: e.app, bundle: e.bundle) ?? T("main.dictation.unknown_app"),
                                text: isFailed ? T("home.entry.failed", DictationHistoryModel.duration(e.duration))
                                               : DictationEntry.preview(e.finalText)))
            }
            if !done.isEmpty { retrying.subtract(done) }
            saidTexts.keep(only: all.map(\.id), of: all.count)
        }
        if Capability.cards.isOn {
            for s in snapper.cards + snapper.recentlyTaken where CardsPage.matches(s, search) {
                let k = HomeModel.cardKey(s)
                shots[k] = s
                let name = s.ref != nil ? T("home.entry.file") : T(s.kind == .voice ? "home.entry.voice" : "home.entry.snap")
                let words = s.words?.replacingOccurrences(of: "\n", with: " ")
                    ?? (s.kind == .voice ? HangingCards.statusText(s.note.status) : s.refURL?.lastPathComponent) ?? ""
                cs.append(.init(kind: .card, key: k, time: Date(timeIntervalSince1970: s.wall), source: name, text: words))
            }
        }
        if Capability.screenText.isOn {
            let all = ScreenTextHistory.shared.load()
            for e in all {
                // (one more than can show tells merge the list goes on)
                if sts.count > HomeFeed.limit { break }
                guard !searching || screenSearched.matches(e.id, [e.text, e.source, e.app], search) else { continue }
                screenTexts[e.id] = e
                sts.append(.init(kind: .screenText, key: e.id, time: e.time, source: T(e.translated || e.wasInterrupted ? "home.entry.translation" : "home.entry.text")
                                    + (AppNames.display(name: e.app, bundle: e.bundle).map { " · " + $0 } ?? ""),
                                 text: ScreenTextEntry.preview(e.text)))
            }
            screenSearched.keep(only: all.map(\.id), of: all.count)
        }
        if Capability.recording.isOn, let reader = MainWindowController.shared.model.reader {
            indexVersion = reader.dataVersion
            var iq = ItemQuery()
            iq.sort = "created"
            iq.limit = searching ? HomeFeed.limit + 1 : 10
            if searching { iq.text = search.text }
            // every recording, with its state word: "Recording · 3:12 · 2 items" over the first thing said in it (else
            // "Untitled recording"); a search looks at all of them, not only the newest
            for r in RecordingLook.rows(reader, limit: searching ? nil : 40) where search.matches([RecordingLook.source(r), RecordingLook.line(r)]) {
                recordings[r.facts.dir] = r
                rs.append(.init(kind: .recording, key: r.facts.dir, time: Date(timeIntervalSince1970: r.facts.created ?? 0),
                                source: RecordingLook.source(r), text: RecordingLook.line(r)))
            }
            for it in (try? reader.items(iq)) ?? [] {
                items[it.uid] = it
                let project = it.projectID == "inbox" ? T("project.inbox") : it.projectName
                its.append(.init(kind: .item, key: it.uid, time: Date(timeIntervalSince1970: it.created),
                                 source: it.itemID.isEmpty ? project : it.itemID + " · " + project, text: it.title,
                                 match: search.matches([it.title]) ? nil : matched(it, reader)))
            }
        } else {
            indexVersion = 0
        }
        let f = HomeFeed.merge(dictations: ds, cards: cs, screenTexts: sts, recordings: rs, items: its,
                               whole: searching ? [.recording] : [], off: Capability.off)
        if f != feed {
            feed = f
            days = HomeFeed.days(f.entries)
        }
        keepCursor()
    }

    /// The words around the match, for an item whose title doesn't have it ("CSV export is garbled" for "coupon").
    private func matched(_ it: ItemRow, _ reader: IndexReader) -> String? {
        IndexReader.snippet([it.quote, reader.body(uid: it.uid) ?? ""].map { $0.replacingOccurrences(of: "\n", with: " ") }, search.terms, width: 60)?
            .replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
    }

    func entry(_ id: String) -> HomeFeed.Entry? { feed.entries.first { $0.id == id } }

    private var thumbs: [String: CGImage] = [:]
    /// A snap's picture for its row: cut to the row's 86 × 50 from its top-left corner, as a tile of the Cards panel
    /// (CardTile.topLeading: a window's title stays in view). nil: a voice note, or no picture.
    func thumb(_ key: String) -> CGImage? {
        if let t = thumbs[key] { return t }
        guard let s = shots[key], s.kind == .shot, let img = s.markedThumb ?? s.thumb else { return nil }
        let t = CardTile.topLeading(img, box: HomeMetrics.thumb)
        thumbs[key] = t
        return t
    }

    /// The links that close the timeline: one per kind that has anything ("Show all dictation") — in a search, one per kind
    /// with more results than show here, and its page opens on the same search (`link`).
    /// Recordings have no page of their own: no link of theirs.
    var closing: [(id: String, title: String)] {
        feed.links(searching: searching).compactMap { k in
            switch k {
            case .dictation: return ("all.dictation", T("home.all.dictation"))
            case .card: return ("all.cards", T("home.all.cards"))
            case .screenText: return ("all.screen_text", T("home.all.screen_text"))
            case .recording: return nil
            case .item: return ("all.items", T("home.all.items"))
            }
        }
    }

    // MARK: the keyboard's walk

    var walk: HomeFeed.Walk {
        HomeFeed.Walk(keys: searching ? [] : keys.map(\.id), fixes: searching ? [] : troubles.map(\.id), entries: feed.entries.map(\.id),
                      closing: closing.map(\.id))
    }

    private func keepCursor() {
        let k = walk.keep(cursor)
        if k != cursor { cursor = k }
        if let p = pointed, !walk.contains(p) { pointed = nil }
    }

    /// Puts the keyboard on a stop (`keyboard`: moved there with a key — the ring shows and it scrolls into view).
    func select(_ s: HomeFeed.Stop?, keyboard k: Bool) {
        if let s, !walk.contains(s) { return }
        cursor = s
        keyboard = k && s != nil
        if k, let s { reveal = (s, (reveal?.seq ?? 0) + 1) }
        takeFocus()
    }

    func takeFocus() {
        guard let v = keyView, let w = v.window, w.firstResponder !== v else { return }
        w.makeFirstResponder(v)
    }

    /// A key the page takes; false: not ours (the window goes on with it).
    func key(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (Int(e.keyCode), mods) {
        case (125, []): return key("down")
        case (126, []): return key("up")
        case (123, []): return key("left")
        case (124, []): return key("right")
        case (48, []): return key("tab")
        case (48, [.shift]): return key("backtab")
        case (36, []), (76, []): return key("return")
        case (49, []): return key("space")
        case (53, []): return key("esc")
        case (8, [.command]): return key("copy")
        default: return typeToSearch(e)
        }
    }

    /// A letter or a digit starts a search with it, as on the Cards page ("/" only goes to the field).
    private func typeToSearch(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .option, .control]).isEmpty, let ch = e.characters, !ch.isEmpty, let f = field else { return false }
        if ch == "/" { f.take(); return true }
        guard ch.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }) else { return false }
        f.take()
        f.currentEditor()?.keyDown(with: e)        // through the field's editor, so an input method composes as usual
        return true
    }

    /// From the field into the results (↓ ↩), or back to the page (Esc).
    func leaveSearch(into results: Bool) {
        searchNow()
        takeFocus()
        if results, let f = feed.entries.first { select(.entry(f.id), keyboard: true) }
    }

    @discardableResult
    func key(_ name: String) -> Bool {
        let w = walk
        switch name {
        case "down", "up": select(w.vertical(from: cursor, down: name == "down"), keyboard: true)
        case "left", "right":
            guard case .key? = cursor else { return false }
            select(w.horizontal(from: cursor, right: name == "right"), keyboard: true)
        case "tab", "backtab": select(w.tab(from: cursor, forward: name == "tab"), keyboard: true)
        case "return", "space":
            switch cursor {
            case .key(let k)?: press(k)
            case .fix(let c)?: fix(c)
            case .link(let id)?: link(id)
            case .entry(let id)?:
                guard name == "return" else { return false }
                primary(id)
            case nil: return false
            }
        case "esc":
            guard cursor != nil else { return false }
            select(nil, keyboard: false)
        case "copy":
            guard case .entry(let id)? = cursor else { return false }
            copy(id)
        default: return false
        }
        return true
    }

    func testKey(_ name: String) { emit(["event": "home_key", "key": name, "taken": key(name)]) }

    /// A stop by its test name: "key:snap", "fix:dictation", "link:all.cards", or an entry's id.
    static func stop(named s: String) -> HomeFeed.Stop {
        let p = s.split(separator: ":", maxSplits: 1).map(String.init)
        switch (p.first, p.count) {
        case ("key"?, 2): return .key(p[1])
        case ("fix"?, 2): return .fix(p[1])
        case ("link"?, 2): return .link(p[1])
        default: return .entry(s)
        }
    }

    static func name(of s: HomeFeed.Stop?) -> String {
        switch s {
        case .key(let id)?: return "key:" + id
        case .fix(let id)?: return "fix:" + id
        case .link(let id)?: return "link:" + id
        case .entry(let id)?: return id
        case nil: return ""
        }
    }

    // MARK: what the stops do

    /// The one button of a line that says what stands in the way.
    func fix(_ id: String) {
        guard let kind = troubles.first(where: { $0.id == id })?.fixKind else { return }
        emit(["event": "home", "action": "fix", "capability": id, "kind": kind])
        switch kind {
        case "permission": Dictation.shared.openSetup(from: "home")
        case "speech": Onboarding.shared.show(step: 2)
        case "model": Dictation.getSpeechModel(from: "home")
        case "choose_model": SpeechPane.showDictationModels()
        case "download": ModelDownloads.showProgress()
        case "quit_other": HotkeySettings.shared.quitOthers()
        case "dictation_settings": AppEnvironment.settings?.show(pane: SettingsPane.dictation.rawValue)
        case "keys": AppEnvironment.settings?.show(pane: SettingsPane.shortcuts.rawValue)
        case "phone": MainWindowController.shared.go(.phone)
        default: break
        }
    }

    func link(_ id: String) {
        emit(["event": "home", "action": "link", "id": id])
        let w = MainWindowController.shared
        // (from a search: the page finds the same)
        let q = searching ? search.text : nil
        switch id {
        case "all.dictation": w.showDictation(finding: q)
        case "all.cards": w.go(.cards)
            if let q {
                FeatureTab.cards.tab = .main
                (w.fullPage(.cards) as? CardsPage)?.setQuery(q)
            }
        case "all.screen_text": w.go(.screenText)
            if let q {
                FeatureTab.screenText.tab = .main
                ScreenTextPageModel.shared.query = q
            }
        case "all.items": w.go(.all)
            if let q { w.findItems(q) }
        default: break
        }
    }

    /// A timeline row's main action (double-click, ↩, its button): a dictation's text is copied, a card is copied as a
    /// click on its tile in the Cards panel copies it, an item opens in its place, a recording opens (Recordings.opens:
    /// organising it is its menu's, never a double-click's).
    func primary(_ id: String) {
        guard let e = entry(id) else { return }
        if failed.contains(e.key) { return retry(e.key) }
        if e.kind == .recording, let r = recordings[e.key] {
            return RecordingLook.run(Recordings.opens(r), r)
        }
        if e.kind == .item {
            emit(["event": "home", "action": "open_item", "uid": e.key])
            MainWindowController.shared.reveal(uid: e.key)
        } else {
            copy(id)
        }
    }

    /// A failed dictation's Retry: the recording again, the text onto the clipboard (DictationRetry).
    func retry(_ key: String) {
        guard !retrying.contains(key) else { return }
        emit(["event": "home", "action": "retry", "id": key])
        retrying.insert(key)
        Dictation.shared.retry(key, via: "home", copy: true)
        // a retry that fails again leaves the row as it was
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            MainActor.assumeIsolated { _ = self?.retrying.remove(key) }
        }
    }

    /// ⌘C: the dictation's text, the screen text (the translation, for one), the card (picture and note, HangingCards.copyShot), the item's id and title.
    func copy(_ id: String) {
        guard let e = entry(id) else { return }
        var ok = true
        switch e.kind {
        case .dictation:
            if failed.contains(e.key) { return retry(e.key) }       // nothing to copy yet: Retry gives it
            DictationInsert.copy(dictations[e.key]?.finalText ?? e.text)
        case .card: ok = shots[e.key].map { HangingCards.copyShot($0, .click) } ?? false
        case .screenText: DictationInsert.copy(screenTexts[e.key]?.text ?? e.text)
        case .item: DictationInsert.copy(items[e.key].map { $0.itemID.isEmpty ? $0.title : $0.itemID + " " + $0.title } ?? e.text)
        case .recording:
            guard !e.text.isEmpty else { return }
            DictationInsert.copy(e.text)
        }
        emit(["event": "home", "action": "copy", "id": id, "ok": ok])
        guard ok else { return }
        copied = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            MainActor.assumeIsolated { if self?.copied == id { self?.copied = nil } }
        }
    }

    // MARK: tests

    var state: [String: Any] {
        ["event": "home_state",
         "keys": keys.map { ["id": $0.id, "name": $0.name, "caps": $0.caps.joined() + ($0.dim ? "?" : "")] },
         "troubles": troubles.map { ["id": $0.id, "text": $0.text, "fix": $0.fix, "fix_kind": $0.fixKind] },
         "off": Capability.off.map(\.rawValue).sorted(), "query": query,
         "feed": feed.entries.prefix(8).map { ["id": $0.id, "source": $0.source, "text": String($0.text.prefix(60)),
                                              "time": DictationHistoryModel.time($0.time)] },
         "count": feed.entries.count, "ids": feed.entries.map(\.id),
         "days": days.map { DictationHistoryModel.dayTitle($0.day) + " (\($0.rows.count))" },
         "kinds": feed.kinds.map(\.rawValue), "cut": feed.cut.map(\.rawValue).sorted(),
         "cursor": HomeModel.name(of: cursor), "keyboard": keyboard, "focused": focused, "copied": copied ?? NSNull()]
    }
}

// MARK: - the page's views in AppKit: the keyboard

/// The page: the SwiftUI column in a view that has the keyboard (the window's first responder while Home shows —
/// MainWindowController.focusList), so every key has one place to go whatever was clicked last.
final class HomeViewController: NSViewController {
    let model: HomeModel
    init(model: HomeModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let v = HomeKeyView(model: model)
        let host = HomeHost(rootView: HomeView(m: model))
        host.frame = v.bounds
        host.autoresizingMask = [.width, .height]
        if #available(macOS 13.0, *) { host.sizingOptions = [] }       // the window sizes the page
        v.addSubview(host)
        model.keyView = v
        view = v
    }
}

/// The SwiftUI column never takes the keyboard itself: a click on it leaves the page's key view the first responder.
final class HomeHost: NSHostingView<HomeView> {
    override var acceptsFirstResponder: Bool { false }
    required init(rootView: HomeView) { super.init(rootView: rootView) }
    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }
}

final class HomeKeyView: NSView {
    let model: HomeModel
    private var keyObservers: [NSObjectProtocol] = []

    init(model: HomeModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 700, height: 600))
        focusRingType = .none            // the stop under the keyboard draws its own ring
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool {
        model.focused = window?.isKeyWindow ?? false
        return true
    }
    override func resignFirstResponder() -> Bool {
        model.focused = false
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        keyObservers.forEach(NotificationCenter.default.removeObserver)
        keyObservers = []
        guard let w = window else { return }
        for n in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            keyObservers.append(NotificationCenter.default.addObserver(forName: n, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let w = self.window else { return }
                    self.model.focused = w.isKeyWindow && w.firstResponder === self
                }
            })
        }
    }

    override func keyDown(with e: NSEvent) {
        if model.key(e) { return }
        // the keys that scroll a page, for the column's scroll view
        if let s = HomeKeyView.scrollView(in: self), let doc = s.documentView {
            let clip = s.contentView, page = clip.bounds.height - 40
            var y: CGFloat?
            switch Int(e.keyCode) {
            case 116: y = clip.bounds.minY + (doc.isFlipped ? -page : page)        // Page Up
            case 121: y = clip.bounds.minY + (doc.isFlipped ? page : -page)        // Page Down
            case 115: y = doc.isFlipped ? 0 : doc.bounds.height                    // Home
            case 119: y = doc.isFlipped ? doc.bounds.height : 0                    // End
            default: break
            }
            if let y {
                let top = max(0, min(y, doc.bounds.height - clip.bounds.height))
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: top))
                s.reflectScrolledClipView(clip)
                return
            }
        }
        super.keyDown(with: e)
    }

    static func scrollView(in v: NSView) -> NSScrollView? {
        if let s = v as? NSScrollView { return s }
        for c in v.subviews { if let s = scrollView(in: c) { return s } }
        return nil
    }

    /// Edit ▸ Copy (⌘C): the selected timeline row.
    @objc func copy(_ sender: Any?) { model.key("copy") }
    override func responds(to sel: Selector!) -> Bool {
        if sel == #selector(copy(_:)) { if case .entry? = model.cursor { return true } else { return false } }
        return super.responds(to: sel)
    }

    override func isAccessibilityElement() -> Bool { false }
}
