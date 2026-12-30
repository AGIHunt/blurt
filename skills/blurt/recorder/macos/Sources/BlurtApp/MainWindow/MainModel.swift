// What the main window shows: the sidebar place, the filters, the search text — and the matching rows, read straight
// from index.db (IndexReader v3, read-only) — plus the projects (projects.json, K2) and the running jobs (K4).
// Reloads are synchronous on the main thread: on 20k items a filter change is ~10 ms and a search ~5–10 ms
// (Tests/BlurtCoreTests), so there is nothing to gain from going async and a lot of flicker to lose. Rows are fetched
// a page at a time: the table only ever asks for what is on screen.
//
// Places (K2 / K3):
//   Inbox        what needs you: new items and items an agent says are finished (new + to_verify)
//   In Progress  handed off, in progress, to verify — with the running jobs above the list
//   Unassigned   items not filed under a project yet (the inbox store); those an organizing run suggested a project
//                for come first, each project's together, with "Looks like X · Move All (3)" above the list
//   All Items    everything, as a full table
//   Dictation    not items: what was dictated into other apps (DictationPage.swift replaces both columns)
//   <project>    one opened folder
//   <session>    one capture batch (a recording, a snap batch), reached from a job or a link
//
// Filters (kinds, State) are per place (BlurtCore/PlaceFilters.swift); the search text is the window's.
import AppKit
import BlurtCore

enum Scope: Hashable {
    case inbox, inProgress, unassigned, all
    /// the Dictation page (DictationPage.swift): no item rows
    case dictation
    /// Home (HomePage.swift): what Blurt does, a card each, and what you made lately
    case home
    /// the cards under the notch and the used ones (CardsPage.swift)
    case cards
    /// the phones paired with this Mac (PhonePage.swift)
    case phone
    /// what ⌥C and ⌥T read and translated (ScreenTextPage.swift)
    case screenText
    /// Settings (Settings/SettingsScreen.swift): what is global; a feature's options are on its own page
    case settings
    case project(String)
    case session(String)

    var key: String {
        switch self {
        case .inbox: return "inbox"
        case .inProgress: return "progress"
        case .unassigned: return "unassigned"
        case .all: return "all"
        case .dictation: return "dictation"
        case .home: return "home"
        case .cards: return "cards"
        case .phone: return "phone"
        case .screenText: return "screen_text"
        case .settings: return "settings"
        case .project(let p): return "project:" + p
        case .session(let s): return "session:" + s
        }
    }

    init?(key: String) {
        switch key {
        case "inbox": self = .inbox
        case "progress": self = .inProgress
        case "unassigned": self = .unassigned
        case "all": self = .all
        case "dictation": self = .dictation
        case "home": self = .home
        case "cards": self = .cards
        case "phone": self = .phone
        case "screen_text": self = .screenText
        case "settings": self = .settings
        default:
            if key.hasPrefix("project:") { self = .project(String(key.dropFirst(8))) }
            else if key.hasPrefix("session:") { self = .session(String(key.dropFirst(8))) }
            else { return nil }
        }
    }

    /// A page of its own in place of the items' list and detail: nothing of the items (rows, filters, the Item menu)
    /// applies there.
    var isPage: Bool {
        switch self { case .dictation, .home, .cards, .phone, .screenText, .settings: return true; default: return false }
    }
    /// The capability a place belongs to (nil: Home and Settings, always there): with it off the place is not in the sidebar, and
    /// a window that remembers being there opens on Home.
    var capability: Capability? {
        switch self {
        case .home, .settings: return nil
        case .dictation: return .dictation
        case .cards: return .cards
        case .phone: return .phone
        case .screenText: return .screenText
        default: return .recording
        }
    }
    /// Every place is the one dense list (one row grammar: kind, id, title, state, date) — no column table anywhere.
    var isTable: Bool { false }
    /// How the place groups its rows (ListSections): the Inbox by project (the one project order, Unassigned last), so a
    /// row never repeats its project's name; In Progress, All Items and a project by state, what needs you first, so a
    /// row needs no state mark at rest. Unassigned keeps its suggested-project runs; a session its capture order.
    var grouping: Grouping {
        switch self {
        case .inbox: return .project
        case .inProgress, .all, .project: return .state
        default: return .none
        }
    }
    /// Whether the running jobs show above the list.
    var showsJobs: Bool {
        switch self { case .inbox, .inProgress, .project, .unassigned: return true; default: return false }
    }
    /// The project new captures and moves default to here (nil = none in particular).
    var projectID: String? {
        switch self { case .project(let p): return p; case .unassigned: return "inbox"; default: return nil }
    }
}

enum Grouping { case none, project, state }

/// The state of the index itself, for the first-run / empty states.
enum IndexState: Equatable {
    case ready, missing, scanning, noScripts, outdated, failed(String)
}

/// One project in the sidebar: the registry's entry and the index's counts.
struct ProjectEntry: Equatable {
    let id: String, name: String, key: String, path: URL
    let registered: Bool, exists: Bool, pinned: Bool
    var open = 0, inbox = 0
}

final class MainModel {
    private(set) var reader: IndexReader?
    private(set) var indexState: IndexState = .missing

    /// The place on show. Each place keeps its own kinds and State filter (PlaceFilters): going somewhere puts that
    /// place's back, and the one left keeps what it had.
    var scope: Scope = .inbox {
        didSet {
            guard scope != oldValue else { return }
            filters.set(currentFilter, for: oldValue.key)
            applyFilters()
        }
    }
    var kinds: Set<String> = []                 // empty = every kind
    var state: String?                          // nil = all but discarded | "inbox" (needs you) | one of Lifecycle.states
    /// The other places' filters (the one on show lives in kinds / state).
    var filters = PlaceFilters()
    var text = ""
    var sort = "updated"
    var ascending = false

    private(set) var uids: [String] = []
    private(set) var counts = IndexCounts()
    private(set) var projects: [ProjectEntry] = []
    private(set) var jobs: [Job] = []            // active ones for this place (and failures waiting), newest first
    /// the recordings this place lists at the top (BlurtCore Recordings.listed): their organising jobs are their rows,
    /// not in `jobs`
    private(set) var recordings: [Recordings.Row] = []
    /// the newest recordings' facts, read again with the index (reload); their state follows the jobs (reloadJobs)
    private(set) var recordingFacts: [Recordings.Facts] = []
    /// Unassigned only: its items by the project an organizing run suggested (the sidebar's order)
    private(set) var suggestionGroups: [SuggestionGroup] = []
    private(set) var lastReloadMS = 0.0
    /// The grouped places: the run starting at each row that starts one (the row draws its header) — none when the
    /// list is one group only.
    private(set) var sections: [Int: ListSection] = [:]
    func section(at row: Int) -> ListSection? { sections[row] }
    /// The group a row is in (a project id, "inbox", or a state) while the list is grouped; nil otherwise.
    func groupKey(at row: Int) -> String? { rowKeys.indices.contains(row) ? rowKeys[row] : nil }
    /// The first row of the group a row is in (where its header is drawn).
    func groupStart(at row: Int) -> Int { sections.keys.filter { $0 <= row }.max() ?? 0 }
    /// Each row's group key (a project id or a state), in row order, while the list is grouped.
    private var rowKeys: [String] = []
    /// How the list on show is grouped: the place's way, none while searching (a search is one ranked list).
    var grouping: Grouping { text.trimmingCharacters(in: .whitespaces).isEmpty ? scope.grouping : .none }
    /// How many items the place holds with no search and no filter: "12 of 52" while one is on.
    private(set) var placeTotal = 0

    /// Tests (wp6 `mainempty KIND`): the place really shows as empty — no rows, the counts a world like that has, the
    /// index in that state — so the whole window (sidebar, heading, detail, filter line) follows, as it would. nil: off.
    var testEmpty: String? {
        didSet { if testEmpty == nil, oldValue != nil { reader = nil; open(); reloadAll() } }
    }
    /// The project the `missing` test treats as moved away.
    var testMissing: String?
    /// The project the `project` test shows as having nothing yet.
    var testEmptyProject: String?
    /// The first scan was started (once a launch, when the window finds no index).
    private var firstScanStarted = false

    private var pages: [Int: [ItemRow]] = [:]
    private let pageSize = 100
    private var version = 0
    private var poll: Timer?

    /// Called after every reload (rows may have changed) / when the sidebar's data changed / the jobs changed.
    var onReload: (() -> Void)?
    var onSidebar: (() -> Void)?
    var onIndexState: (() -> Void)?
    var onJobs: (() -> Void)?

    var rowCount: Int { uids.count }
    var filtered: Bool { !kinds.isEmpty || shownState != nil || !text.trimmingCharacters(in: .whitespaces).isEmpty }
    /// The State filter as this place applies it: none where there is no State control to show it.
    var shownState: String? { PlaceFilters.showsState(scope.key) ? state : nil }
    var currentFilter: PlaceFilter { PlaceFilter(kinds: Array(kinds), state: state) }
    /// Every place's filters, the one on show included (saved with the window state).
    var allFilters: PlaceFilters {
        var f = filters
        f.set(currentFilter, for: scope.key)
        return f
    }
    /// The place's own filters on show (after `scope` or `filters` were set from outside).
    func applyFilters() {
        let f = filters.filter(for: scope.key)
        kinds = Set(f.kinds)
        state = f.state
    }
    /// No items anywhere yet, discarded ones included (a first run): no filters to offer, no detail to point at.
    var isEmptyWorld: Bool { indexState == .ready && counts.all == 0 && counts.discarded == 0 }
    /// Nothing is listed at all: the index isn't ready (missing, being read, outdated, failed) and holds nothing to show.
    var nothingListed: Bool { indexState != .ready }
    /// The place has no rows and no search or filter emptied it: the empty state owns the window (no detail, no
    /// filter line, no counts beside the title).
    var placeIsEmpty: Bool { rowCount == 0 && !filtered }
    /// Whether a project's folder is gone (moved, renamed, an unplugged disk).
    func folderMissing(_ p: String) -> Bool {
        if testMissing == p { return true }
        guard let e = project(id: p), e.registered else { return false }
        return !FileManager.default.fileExists(atPath: e.path.path)
    }

    /// The first scan, started by itself when the window finds no index (once a launch): "Listing your items…" —
    /// there is nothing to ask the user.
    func startFirstScan() {
        guard indexState == .missing, !firstScanStarted, testEmpty == nil, Scripts.has("index.py") else { return }
        firstScanStarted = true
        scan()
    }
    /// Whether the scan running is the first (nothing was listed before it).
    private(set) var firstScan = false
    /// A rescan runs over the list on show (the heading says "Updating…").
    private(set) var rescanning = false

    init() {
        open()
        poll = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in self?.tick() }
    }

    deinit { poll?.invalidate() }

    // MARK: index lifecycle

    func open() {
        do {
            let r = try IndexReader(url: BlurtPaths.indexDB)
            reader = r
            version = r.dataVersion
            indexState = r.lastFullScan() == nil && (try? r.count(ItemQuery())) == 0 ? .missing : .ready
        } catch IndexError.schema {
            reader = nil
            indexState = .outdated          // a v1 index: index.py rebuilds it on its next scan
        } catch {
            reader = nil
            indexState = Scripts.has("index.py") ? .missing : .noScripts
        }
        onIndexState?()
    }

    /// Full scan (first run, an outdated index, menu "Rescan"); the model reloads when index.py is done.
    func scan() {
        guard Scripts.has("index.py") else { indexState = .noScripts; onIndexState?(); return }
        let before = indexState
        // a rescan over a list on show keeps the list (its rows, selection and detail stay usable); only a first read,
        // with nothing listed yet, takes the window
        firstScan = before != .ready
        if firstScan { indexState = .scanning } else { rescanning = true }
        onIndexState?()
        Scripts.indexScan { [weak self] r in
            guard let self = self else { return }
            self.rescanning = false
            self.firstScan = false
            // files it skipped are said once; a failure with lists already showing says so (Try Again) instead of
            // staying quiet — the empty window shows its own failed state
            let failed: Bool = { if case .failure = r { return true } else { return false } }()
            if !failed || before == .ready { ScanReport.handle(r, retry: { [weak self] in self?.scan() }) }
            switch r {
            case .success:
                self.reader = nil
                self.open()
                if self.indexState == .missing { self.indexState = .ready }   // scanned, just nothing captured yet
                self.onIndexState?()
                self.reloadAll()
            case .failure(let e):
                NSLog("blurt main window: index scan failed: %@", "\(e)")
                self.indexState = before == .ready ? .ready : .failed("\(e)")
                self.onIndexState?()
            }
        }
    }

    /// Tests: show the place as it is in that state (see `testEmpty`); nil puts the real world back.
    func setTestEmpty(_ k: String?) {
        testEmpty = k
        guard let k = k else { return }
        firstScan = false
        switch k {
        case "no_index": indexState = .missing
        case "outdated": indexState = .outdated
        case "failed": indexState = .failed("index.py scan: exit 1")
        case "scanning": indexState = .scanning; firstScan = true
        default: indexState = .ready
        }
        onIndexState?()
        reloadAll()
    }

    /// index.py committed something (an agent's items.py write, our own ops, the watcher's update).
    private func tick() {
        guard testEmpty == nil else { return }
        guard let r = reader else {
            if FileManager.default.fileExists(atPath: BlurtPaths.indexDB.path), indexState != .scanning {
                open()
                if reader != nil { reloadAll(); onIndexState?() }
            }
            return
        }
        let v = r.dataVersion
        if v != version {
            version = v
            let wasMissing = indexState == .missing
            if wasMissing { indexState = .ready }
            reloadAll()
            if wasMissing { onIndexState?() }
        }
    }

    // MARK: queries

    var query: ItemQuery {
        let state = shownState
        var q = ItemQuery(text: text, kinds: kinds.sorted(), states: state.flatMap { $0 == "inbox" ? nil : [$0] } ?? [],
                          inbox: state == "inbox", sort: sort, limit: 0)
        q.ascending = ascending
        switch scope {
        case .inbox: q.inbox = true
        case .inProgress: if state == nil { q.states = Lifecycle.states.filter(Lifecycle.active.contains) }
        case .unassigned: q.project = "inbox"; q.bySuggestion = true     // each suggested project's items together
        case .project(let p): q.project = p
        case .session(let s): q.session = s; if sort == "updated" && !ascending { q.sort = "t_start" }
        case .all, .dictation, .home, .cards, .phone, .screenText, .settings: break
        }
        return q
    }

    func reloadAll() {
        reloadSidebar()
        reload()
    }

    func reloadSidebar() {
        let byID = Dictionary(((try? reader?.projects()) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        counts = (try? reader?.counts()) ?? IndexCounts()
        // the user's own order (ProjectStore.ordered): pinned, then as they dragged them, a folder opened last; using a
        // project never moves it, so ⌘5–⌘9 keep going to the same five (the capture switcher keeps recency)
        var list = ProjectStore.shared.ordered.map { p -> ProjectEntry in
            var e = ProjectEntry(id: p.id, name: p.name, key: p.key, path: p.path, registered: true, exists: p.exists && testMissing != p.id,
                                 pinned: p.pinned)
            e.open = byID[p.id]?.openItems ?? 0
            e.inbox = byID[p.id]?.inbox ?? 0
            return e
        }
        if let k = testEmpty {
            // the counts a world in that state has (tests: `mainempty KIND`)
            switch k {
            case "inbox_zero":
                counts.inbox = 0; counts.new = 0; counts.toVerify = 0
                for i in list.indices { list[i].inbox = 0 }
            case "progress": counts.active = 0; counts.toVerify = 0; counts.inbox = counts.new
            case "unassigned": counts.unassigned = 0
            case "project": if let i = list.firstIndex(where: { $0.id == testEmptyProject }) { list[i].inbox = 0; list[i].open = 0 }
            case "discarded": counts.discarded = 0
            case "first", "no_index", "outdated", "failed", "scanning":
                counts = IndexCounts()
                if k == "first" { list = [] } else { for i in list.indices { list[i].inbox = 0; list[i].open = 0 } }
            default: break
            }
        }
        // folders the index found that aren't opened as projects (v0.6 workspaces): listed, dimmed, with their items
        let known = Set(list.map(\.id))
        for r in byID.values.sorted(by: { $0.name < $1.name }) where testEmpty == nil && !r.isInbox && !known.contains(r.id) && (r.openItems > 0 || r.inbox > 0) {
            var e = ProjectEntry(id: r.id, name: r.name, key: r.key, path: URL(fileURLWithPath: r.path), registered: false,
                                 exists: FileManager.default.fileExists(atPath: r.path), pinned: false)
            e.open = r.openItems
            e.inbox = r.inbox
            list.append(e)
        }
        projects = list
        onSidebar?()
    }

    /// The running jobs, and organising that failed and still waits for a Retry or Dismiss (JobFailures): a recording
    /// whose organising failed has no items to be found by, so its job stays in its place until then.
    /// A recording's organising job is drawn as the recording's row (RecordingsSection), never as a job row beside it.
    func reloadJobs() {
        let recs = Capability.recording.isOn ? Recordings.rows(recordingFacts, jobs: JobStore.shared.jobs) : []
        let all = Recordings.jobsBeside(JobStore.shared.active + JobFailures.waiting(JobStore.shared.jobs), recs)
        switch scope {
        case .project(let p): jobs = all.filter { $0.project == p }
        case .unassigned: jobs = all.filter { $0.project == "inbox" || $0.project == nil }
        default: jobs = scope.showsJobs ? all : []
        }
        // while searching or filtering, only items
        recordings = filtered || testEmpty != nil ? [] : Recordings.listed(recs, in: recordingPlace)
        onJobs?()
    }

    private var recordingPlace: Recordings.Place {
        switch scope {
        case .inbox: return .needsYou
        case .inProgress: return .inProgress
        case .unassigned: return .unassigned
        case .project(let p): return .project(p)
        default: return .other
        }
    }

    func reload() {
        let t0 = DispatchTime.now().uptimeNanoseconds
        pages.removeAll()
        overrides.removeAll()
        let emptied = testEmpty.map { !["no_results", "no_match"].contains($0) } ?? false
        if scope.isPage || emptied {
            uids = []
            rowKeys = []
        } else if grouping != .none {
            let rows = (try? reader?.uidGroups(query)) ?? []
            let byProject = grouping == .project
            let g = ListSections.grouped(rows.map { (uid: $0.uid, key: byProject ? $0.project : $0.state) },
                                         rank: byProject ? ListSections.projectRank(projects.map(\.id)) : ListSections.stateRank)
            uids = g.uids
            rowKeys = g.keys
        } else {
            uids = (try? reader?.uids(query)) ?? []
            rowKeys = []
        }
        recut()
        // "12 of 52": the place's own count, while a search or a filter narrows it
        if filtered, !scope.isPage, let r = reader {
            let (k, s, t) = (kinds, state, text)
            kinds = []; state = nil; text = ""
            let q = query
            kinds = k; state = s; text = t
            placeTotal = (try? r.count(q)) ?? 0
        } else {
            placeTotal = rowCount
        }
        rowByUID = nil
        // Unassigned: "Looks like X · Move All (3)" — what an organizing run suggested, per registered project, in the
        // order the rows below are in (by the project's name: IndexReader's bySuggestion)
        let byName = projects.filter(\.registered).sorted { $0.name.lowercased() < $1.name.lowercased() }.map(\.id)
        suggestionGroups = scope == .unassigned ? Suggestions.groups((try? reader?.suggestions()) ?? [], known: byName) : []
        lastReloadMS = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
        // (not while searching or filtering: the list is only items then)
        recordingFacts = scope.showsJobs && !filtered && Capability.recording.isOn ? (reader.map { Recordings.load($0, live: RecordingLook.live) } ?? []) : []
        reloadJobs()
        onReload?()
        if ProcessInfo.processInfo.environment["BLURT_PERF"] != nil {    // query, then query + table reload + detail
            let total = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
            NSLog("blurt main window: reload %@ “%@” → %d rows: query %.1f ms, on screen %.1f ms", scope.key, text, rowCount, lastReloadMS, total)
        }
    }

    /// A state change shown at once, before items.py and the index have it (the next reload from index.db agrees, or
    /// puts the truth back if the write failed): the rows take their new state, and those this place no longer lists
    /// (a key pressed in the Inbox, a discard) leave it.
    func optimistic(states: [String: String]) {
        guard !states.isEmpty else { return }
        let allowed = query.allowedStates.map(Set.init)
        overrides.merge(states) { _, n in n }
        let leaving = Set(states.filter { _, s in allowed.map { !$0.contains(s) } ?? (s == "discarded") }.keys)
        if !leaving.isEmpty {
            // the runs shift with the rows that leave: recut them from what stays
            if !rowKeys.isEmpty {
                rowKeys = zip(uids, rowKeys).filter { !leaving.contains($0.0) }.map(\.1)
            }
            uids.removeAll(where: leaving.contains)
            recut()
            rowByUID = nil
        }
        pages.removeAll()           // refetched for what's on screen, with the overrides
        onReload?()
    }
    /// The section headers from the rows' keys: one group alone has none (it would only repeat the place, or the filter).
    private func recut() {
        let runs = ListSections.runs(rowKeys)
        sections = runs.count > 1 ? ListSections.starts(runs) : [:]
    }

    /// States shown before the index has them (optimistic); a reload from the index drops them.
    private var overrides: [String: String] = [:]

    func item(at row: Int) -> ItemRow? {
        guard row >= 0, row < uids.count, let r = reader else { return nil }
        let p = row / pageSize
        if pages[p] == nil {
            let slice = Array(uids[(p * pageSize)..<min((p + 1) * pageSize, uids.count)])
            let rows = (try? r.items(uids: slice, terms: query.terms)) ?? []
            // a uid can vanish between the two queries (index.py committed): keep the row count stable until the reload
            let byUID = Dictionary(rows.map { r -> (String, ItemRow) in
                var r = r
                if let s = overrides[r.uid] { r.state = s }
                return (r.uid, r)
            }, uniquingKeysWith: { a, _ in a })
            pages[p] = slice.map { byUID[$0] ?? ItemRow(uid: $0, itemID: "", kind: "note", title: "…") }
        }
        return pages[p]?[row % pageSize]
    }

    /// uid → row, built on first use after a reload: keeping a big selection (⌘A on 20k rows) across a reload looks
    /// up every selected uid, which was quadratic with firstIndex.
    private var rowByUID: [String: Int]?
    func row(of uid: String) -> Int? {
        if rowByUID == nil { rowByUID = Dictionary(uids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a }) }
        return rowByUID?[uid]
    }

    /// How many of each built-in kind this place lists with its other filters (state, search) as they are — the
    /// Filter menu's counts.
    func kindCounts() -> [String: Int] {
        guard let r = reader, !scope.isPage else { return [:] }
        var out: [String: Int] = [:]
        for k in ["issue", "idea", "note", "task"] {
            var q = query
            q.kinds = [k]
            out[k] = try? r.count(q)
        }
        return out
    }

    /// How many items in All Items the search on show finds (no place, no filters): "Search All Items" in a place's
    /// empty search offers them.
    func matchesInAllItems() -> Int {
        guard let r = reader, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return 0 }
        return (try? r.count(ItemQuery(text: text, limit: 0))) ?? 0
    }

    func project(id: String) -> ProjectEntry? { projects.first { $0.id == id } }
    func sessionRow(id: String) -> SessionRow? { (try? reader?.session(id: id)) ?? nil }
    func itemRow(uid: String) -> ItemRow? { (try? reader?.item(uid: uid)) ?? nil }
    func items(uids: [String]) -> [ItemRow] { (try? reader?.items(uids: uids)) ?? [] }

    /// Title for the window.
    var scopeTitle: String {
        switch scope {
        case .inbox: return T("main.place.inbox")
        case .inProgress: return T("main.place.progress")
        case .unassigned: return T("project.inbox")
        case .all: return T("main.place.all")
        case .dictation: return T("dictation.history.sidebar")
        case .home: return T("home.title")
        case .cards: return T("cards.title")
        case .phone: return T("feature.phone")
        case .screenText: return T("feature.screen_text")
        case .settings: return T("settings.window.title")
        case .project(let p): return project(id: p)?.name ?? ProjectStore.shared.project(id: p)?.name ?? T("main.place.project")
        case .session(let s): return sessionRow(id: s).map(MainModel.title(of:)) ?? T("main.place.session")
        }
    }

    static func title(of s: SessionRow) -> String {
        if let t = s.title, !t.isEmpty { return t }
        let when = s.created.map { Loc.dateTime(Date(timeIntervalSince1970: $0)) } ?? URL(fileURLWithPath: s.dir).lastPathComponent
        switch s.mode {
        case "shots": return T("main.session.snaps", when)
        case "voice": return T("main.session.voice", when)
        default: return T("main.session.recording", when)
        }
    }

    static func relative(_ t: Double) -> String { Loc.relative(Date(timeIntervalSince1970: t)) }
    /// The list's date column: "10:42", "Yesterday", "Mon", "Oct 24" (Loc.listDate).
    static func listDate(_ t: Double) -> String { Loc.listDate(Date(timeIntervalSince1970: t)) }
    static func shortDate(_ t: Double) -> String { Loc.dateTime(Date(timeIntervalSince1970: t)) }
}
