// Blurt's main window: sidebar (places + projects) | items | detail in an NSSplitViewController, a unified toolbar
// (Record and Snap; on the Dictation page its title — what acts on the list sits on the list: its heading's order,
// Filter, New Item and search field, ListHeading; moving and handing off belong to the selection: the detail, the Item
// menu, the context menu, M / ⌘↩, ⌘K), a command palette, context
// menus, Quick Look, a blank detail while there are no items at all (the list's first-run state speaks), window state
// restored from $BLURT_HOME/ui/main-window.json (not UserDefaults: test builds share the bundle id with the user's
// real app and must not disturb its state). Settings is a page of this window too (Settings/SettingsScreen.swift):
// opening it parks the page that was on show, and going back there — the sidebar, Back, the next time the window opens —
// finds it as it was.
//
// Reads come from index.db (MainModel / IndexReader v3), projects.json (ProjectStore) and $BLURT_HOME/jobs
// (JobStore). Every write goes through the CLIs (Scripts): items.py user-ops / state / move, projects.py,
// handoff.py; Hand Off (⌘↩) copies the hand-off instruction for your own agent; Export Hand-off Bundle… (Item menu,
// context menu, ⌘K) runs export_local.py bundle into a .zip picked in a Save sheet ("Packing…" on the island, the action
// off, until it is done). The index follows (items.py updates it in-process, FSEvents
// + `index.py update` catch everything else) and the model reloads when index.db's data_version moves. The writes run
// one after another (writes: SerialWork), and each undoable one is on the window's NSUndoManager from the moment it is
// asked for, so ⌘Z always takes back the latest step, after it has been written.
// This window never opens by itself: no review pops up when processing finishes (K4 notification rules).
import AppKit
import BlurtCore
import Combine
import SwiftUI
import Quartz
import UniformTypeIdentifiers

final class MainWindow: NSWindow {
    weak var controller: MainWindowController?
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if controller?.handleKeyEquivalent(e) == true { return true }
        return super.performKeyEquivalent(with: e)
    }
    /// The trackpad's "Swipe between pages" with three fingers, and a mouse's side buttons: Back and Forward.
    override func swipe(with e: NSEvent) {
        if e.deltaX > 0 { controller?.goBack() } else if e.deltaX < 0 { controller?.goForward() }
    }
    override func otherMouseUp(with e: NSEvent) {
        switch e.buttonNumber {
        case 3: controller?.goBack()
        case 4: controller?.goForward()
        default: super.otherMouseUp(with: e)
        }
    }
}

/// Where the window was: a place, the page of Settings, and what was selected in the items' list there.
struct Visit: Equatable {
    var scope: Scope
    var pane: SettingsPane?
    var selected: [String] = []
    var job: String?
    /// two visits to one page are one step back
    static func == (a: Visit, b: Visit) -> Bool { a.scope == b.scope && a.pane == b.pane }
}

final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSSearchFieldDelegate,
                                  NSMenuDelegate, NSMenuItemValidation, NSToolbarItemValidation, ItemListActions, WebHostActions, SidebarActions, MainWindowHosting {
    static let shared = MainWindowController()

    let model = MainModel()
    let split = NSSplitViewController()
    let sidebar: SidebarController
    let list: ItemListController
    let detail = WebHostController()
    /// this window's writes (items.py, projects.py), in the order they were asked for — an undo after its action
    let writes = SerialWork()
    /// The middle and detail columns: the items and their detail, or the Dictation page's two halves.
    let listColumn: ColumnController
    let detailColumn: ColumnController
    private var page: DictationPage?
    /// The Dictation page (DictationPage.swift), made on first use.
    var dictation: DictationPage {
        if let p = page { return p }
        let p = DictationPage()
        page = p
        entriesWatch = p.model.$entries.sink { [weak self] _ in DispatchQueue.main.async { self?.updateTitle() } }
        return p
    }
    var dictationIfLoaded: DictationPage? { page }
    /// The pages that take the whole content area (the detail column steps aside): Home, Cards, Text & Translation,
    /// Remote Control, Settings — each made on first use.
    private var fullPages: [Scope: FullPage] = [:]
    func fullPage(_ s: Scope) -> FullPage? {
        if let p = fullPages[s] { return p }
        let p: FullPage
        switch s {
        case .home: p = HomePage()
        case .cards: p = CardsPage()
        case .phone: p = PhonePage()
        case .screenText: p = ScreenTextPage()
        case .settings: p = SettingsScreen()
        default: return nil
        }
        fullPages[s] = p
        return p
    }
    private var shownFullPage: FullPage?
    private var entriesWatch: AnyCancellable?
    /// The search field of the list on show: the items' (their heading's) or the Dictation history's.
    var searchField: NSSearchField? {
        if model.scope == .dictation { return dictation.model.tab == .history ? dictation.search : nil }
        if model.scope == .cards { return tab(of: .cards) == .main ? (fullPage(.cards) as? CardsPage)?.search : nil }
        if model.scope == .settings { return (fullPage(.settings) as? SettingsScreen)?.nav.search }
        if model.scope == .home { return MainActor.assumeIsolated { (fullPage(.home) as? HomePage)?.model.field } }
        return model.scope.isPage ? nil : list.heading.search
    }
    var watcher: IndexWatcher?
    var watchedRoots: [String] = []
    lazy var palette = CommandPalette(controller: self)
    private var saveTimer: Timer?
    private var restored = false
    /// Back and Forward (⌘[, ⌘], the toolbar, a swipe): the places the window was at
    private var visits = PageHistory<Visit>()
    private var travelling = false
    /// the place Settings was opened over: gone back to as it was, and what the window remembers
    private var parked: Visit?
    /// the sidebar stepped aside for Settings in a narrow window, and its width before; `sidebarKept`: the user brought
    /// it back, so it stays
    private var sidebarFolded: CGFloat?
    private var sidebarKept = false
    /// The job the detail shows (selected in the jobs section), until another selection replaces it.
    private(set) var shownJob: String?
    /// The reminder sheet while it is up (tests answer it).
    var openAlert: NSAlert?
    /// ⌘Q's one-time "still in the menu bar" toast was shown (saved with the window state).
    /// Export Hand-off Bundle…'s Save panel while it is up (tests read its suggested name, then cancel it).
    var bundlePanel: NSSavePanel?
    /// A hand-off bundle is being packed: the action is off until it is done (one at a time).
    private(set) var bundling = false

    init() {
        sidebar = SidebarController(model: model)
        list = ItemListController(model: model)
        listColumn = ColumnController(list)
        detailColumn = ColumnController(detail)
        let w = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: true)
        super.init(window: w)
        w.controller = self
        w.title = "Blurt"
        w.minSize = NSSize(width: 900, height: 520)
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        w.titlebarSeparatorStyle = .automatic
        w.toolbarStyle = .unified
        // the place's name is ours: the list's heading (ListHeading, DictationPageHeader) or the page's own, which keep
        // their weight in a window that isn't key — the title still names the window (Window menu, Mission Control)
        w.titleVisibility = .hidden
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.delegate = self
        w.setAccessibilityLabel(T("main.window.label"))
        if let appearance = ProcessInfo.processInfo.environment["BLURT_APPEARANCE"] {   // screenshots of both themes
            w.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }

        let side = NSSplitViewItem(sidebarWithViewController: sidebar)
        // every built-in place's name whole (SidebarController.minimumWidth: 197 pt in English, 190 in Chinese); the
        // detail column gives up what the sidebar takes over 190, so the window's minimum stays 900 pt
        let sideMin = SidebarController.minimumWidth
        side.minimumThickness = sideMin
        side.maximumThickness = 320
        side.canCollapse = true
        let content = NSSplitViewItem(contentListWithViewController: listColumn)
        content.minimumThickness = 330     // 190 + 330 + 380 = the window's 900 pt minimum
        let det = NSSplitViewItem(viewController: detailColumn)
        det.minimumThickness = 380 - (sideMin - 190)
        det.canCollapse = true
        det.holdingPriority = .init(249)
        split.addSplitViewItem(side)
        split.addSplitViewItem(content)
        split.addSplitViewItem(det)
        split.splitView.dividerStyle = .thin
        w.contentViewController = split
        w.setContentSize(NSSize(width: 1320, height: 820))   // the content VC sized the window to its views

        let tb = NSToolbar(identifier: "BlurtMain")
        tb.delegate = self
        tb.displayMode = .iconOnly
        tb.allowsUserCustomization = false
        w.toolbar = tb

        list.actions = self
        list.bar.makeMenu = { [weak self] in self?.filterMenu() }
        list.heading.onAdd = { [weak self] in self?.newItem() }
        list.heading.onSort = { [weak self] v in self?.popUp(self?.sortMenu(), under: v) }
        list.heading.onFilter = { [weak self] v in self?.popUp(self?.filterMenu(), under: v) }
        list.heading.search.delegate = self
        detail.actions = self
        sidebar.actions = self
        model.onReload = { [weak self] in
            guard let self = self else { return }
            self.syncPage()             // every way to a place (go, reveal, restore) reloads: the columns follow the scope
            self.list.reload()
            // the same item still selected, but its row changed under it (a state, a move, a renamed folder)
            if self.shownJob == nil, self.list.selectedIDs.count == 1, let it = self.list.selectedItems.first {
                self.detail.refresh(item: it, projects: self.model.projects)
            } else if self.shownJob == nil, self.list.selectedIDs.count > 1, self.detail.showsSelection {
                self.showSelectionSummary()     // a state or a move changed what the buttons can do
            } else if self.shownJob == nil, self.list.selectedIDs.isEmpty, self.detail.showsQuietNothing != self.quietDetail,
                      self.detail.showsNothing {
                self.listSelectionChanged()     // the first item arrived (or the last one went): "Nothing selected" or blank
            }
            self.updateTitle()
            self.fitDetailToPlace()
            self.scheduleSave()
        }
        model.onSidebar = { [weak self] in self?.sidebar.rebuild(); self?.updateWatcher() }
        model.onJobs = { [weak self] in self?.list.reloadJobs() }
        // whether an agent can organise decides a recording's action (Organize, or Set Up an Agent…)
        RecordingLook.refresh { [weak self] in self?.list.reloadJobs() }
        model.onIndexState = { [weak self] in
            guard let self = self else { return }
            self.list.reload()
            self.updateTitle()
            self.syncIndexChrome()
            self.fitDetailToPlace()
            if self.model.indexState == .ready, self.list.table.selectedRow < 0, self.model.rowCount > 0 {
                self.list.table.selectRowIndexes([0], byExtendingSelection: false)
            }
        }
        ProjectStore.shared.onChange = { [weak self] in self?.model.reloadSidebar(); self?.updateTitle(); self?.list.updateEmpty() }
        NotificationCenter.default.addObserver(forName: .blurtJobsChanged, object: nil, queue: .main) { [weak self] n in
            self?.jobsChanged(n.userInfo?["jobs"] as? [Job] ?? [])
        }
        // a changed shortcut (Settings, or the config edited by hand): Record's and Snap's tooltips say the new keys
        NotificationCenter.default.addObserver(forName: HotkeyCenter.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                for i in self?.window?.toolbar?.items ?? [] {
                    if i.itemIdentifier == Self.recordID { i.toolTip = T("main.toolbar.record.tip", hk(.toggleRecord)) }
                    if i.itemIdentifier == Self.snapID { i.toolTip = T("main.toolbar.snap.tip", hk(.snap)) }
                }
            }
        }

        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.saveState(open: self?.window?.isVisible == true)
        }
        // the Cards place's count is the cards hanging under the notch
        NotificationCenter.default.addObserver(forName: .blurtCardsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.restored == true { self?.sidebar.rebuild() } }
        }
        SettingsNavigator.shared.leaving = { [weak self] in
            guard let self, self.model.scope == .settings, self.window?.isVisible == true else { return }
            self.noteVisit()
        }
        // a capability turned on or off (Settings → General): its place comes or goes in the sidebar, the
        // toolbar and the menus follow, and a window standing in a place that just went away goes to its switch
        NotificationCenter.default.addObserver(forName: Capability.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.capabilitiesChanged() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: MainWindowHosting

    /// Search follows the index: off (with a placeholder that says when it comes) while nothing is listed yet. A
    /// window that finds no index starts reading one by itself — there is nothing to ask.
    func syncIndexChrome() {
        let f = list.heading.search
        guard !model.scope.isPage else { return }
        let ready = !model.nothingListed
        if f.isEnabled != ready {
            if !ready, window?.firstResponder === f.currentEditor() { window?.makeFirstResponder(list.table) }
            f.isEnabled = ready
        }
        f.placeholderString = ready ? T("main.search.placeholder") : T("main.search.placeholder_wait")
        if window?.isVisible == true { model.startFirstScan() }
    }

    func show() {
        if !restored { restoreState(); restored = true } else { model.reloadAll() }
        defer { syncIndexChrome() }
        becomeRegular()
        if testBackground { window?.orderBack(nil) } else {
            activateApp()
            window?.makeKeyAndOrderFront(nil)
            window?.orderFrontRegardless()
        }
        if model.scope == .dictation { dictation.didShow() }
        shownFullPage?.didShow()
        if window?.firstResponder == nil || window?.firstResponder === window { focusList() }
    }

    /// The dictations (⌥⌘D, the menu-bar menu's Dictation History…, the palette): the page, not its options. `finding`:
    /// its history, searched for that (Home's search goes on there).
    func showDictation(finding q: String? = nil) {
        show()
        go(.dictation)
        if dictation.model.tab == .options || q != nil { dictation.model.tab = .history }
        if let q { setDictationQuery(q) }
        focusList()
    }

    /// The Dictation page's Lab tab (the Go menu, the palette, the test hooks).
    func showDictationLab() {
        showDictation()
        guard DictationLabModel.enabled else { return }
        dictation.showLab()
    }

    /// The list that is showing: the items' table, or the Dictation page's.
    func focusList() {
        if model.scope == .dictation {
            // SwiftUI builds its table on the next pass
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self = self, self.model.scope == .dictation, let t = self.dictation.table else { return }
                    self.window?.makeFirstResponder(t)
                }
            }
        } else if let s = shownFullPage as? SettingsScreen, model.scope == .settings {
            MainActor.assumeIsolated { s.focusList() }
        } else if let p = shownFullPage, model.scope.isPage {
            window?.makeFirstResponder(p.viewController.view)
        } else {
            window?.makeFirstResponder(list.table)
        }
    }

    func capabilitiesChanged() {
        guard restored else { return }
        // a feature's page went away under the window: Settings, at the switch that brings it back; an item's place: Home
        if let c = model.scope.capability, !c.isOn {
            if SettingsPane.allCases.contains(where: { $0.scope == model.scope }), window?.isVisible == true {
                AppEnvironment.settings?.show(pane: "general/" + SettingsCatalog.featureRow(c))
            } else { go(.home) }
        }
        sidebar.rebuild()
        sidebar.select(model.scope)
        syncToolbar(for: model.scope)
        if NSApp.activationPolicy() == .regular { NSApp.mainMenu = MainMenu.build() }
    }

    /// Home (⌘0, the Go menu, the palette, a capability turned off under the place on show).
    func showHome() {
        show()
        go(.home)
    }

    /// The app the user was in when ⌥H brought the window forward, and whether the window was showing then: ⌥H again
    /// hands the keyboard back to that app and, if ⌥H opened the window, closes it again.
    private var cardsCameFrom: (app: NSRunningApplication?, opened: Bool)?

    /// The Cards page (the menu bar's Show Cards, the island's cards row, Home): the window forward on it.
    func showCards() {
        show()
        MainActor.assumeIsolated { FeatureTab.cards.tab = .main }
        go(.cards)
        focusList()
    }

    // MARK: the features' tabs (FeaturePage.swift, DictationPageHeader)

    /// A feature page's own content, or its options.
    @MainActor func show(tab: SettingsPlace.Tab, of p: SettingsPane) {
        if p == .dictation {
            dictation.model.tab = tab == .options ? .options : tab == .words ? .words : .history
        } else if let f = FeatureTab.of(p), f.tab != tab { f.tab = tab }
    }

    func tab(of p: SettingsPane) -> SettingsPlace.Tab {
        MainActor.assumeIsolated {
            if p == .dictation { return dictationIfLoaded.map { $0.model.tab == .options ? .options : $0.model.tab == .words ? .words : .main } ?? .main }
            return FeatureTab.of(p)?.tab ?? .options
        }
    }

    /// ⌥H: the window forward on the Cards page — or, when it is in front on that page already, away again, the
    /// keyboard back in the app the user was in (BlurtCore CardsPageRules.hotkey).
    func toggleCards(via: String) { toggleCards(via: via, assumeKey: nil) }

    /// `assumeKey`: tests, the window counted as in front (a scripted run can't take the keyboard from the user's app).
    func toggleCards(via: String, assumeKey: Bool?) {
        let key = assumeKey ?? (window?.isKeyWindow == true && NSApp.isActive)
        let act = CardsPageRules.hotkey(windowKey: key, onCards: model.scope == .cards && tab(of: .cards) == .main)
        switch act {
        case .open:
            let front = NSWorkspace.shared.frontmostApplication
            let other = front.flatMap { $0.processIdentifier == getpid() ? nil : $0 }
            cardsCameFrom = (other, window?.isVisible != true)
            showCards()
        case .hide:
            let from = cardsCameFrom
            cardsCameFrom = nil
            // opened by ⌥H (or nothing known of how it came): it closes, as the window's close button would; it was
            // showing already: it stays where it was, behind the app the keyboard goes back to
            if from?.opened ?? true { window?.close() }
            if let app = from?.app, !app.isTerminated { app.activate() }
        }
        emit(["event": "cards_hotkey", "via": via, "action": act == .open ? "open" : "hide", "was_key": key,
              "visible": window?.isVisible == true, "scope": "\(model.scope)"])
    }

    /// The columns follow the scope: the Dictation page in place of the items and their detail (each list with its own
    /// search field), and the toolbar without the items' actions there.
    func syncPage() {
        let scope = model.scope
        let full = fullPage(scope)
        let want: NSViewController = scope == .dictation ? dictation.list : full?.viewController ?? list
        guard listColumn.current !== want else { return }
        if listColumn.current === page?.list { page?.didHide() }
        shownFullPage?.didHide()
        shownFullPage = full
        syncToolbar(for: scope)
        if scope == .dictation {
            let p = dictation
            p.search.delegate = self
            listColumn.show(p.list)
            detailColumn.show(p.detail)
            p.didShow()
        } else if let f = full {
            listColumn.show(f.viewController)
            detailColumn.show(detail)
            f.didShow()
        } else {
            listColumn.show(list)
            detailColumn.show(detail)
        }
        fitSidebar()
        if scope.isPage, QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { QLPreviewPanel.shared().orderOut(nil) }
    }

    /// Tests and the search field: the Dictation page's search.
    func setDictationQuery(_ q: String) {
        dictation.model.query = q
        if dictation.search.stringValue != q { dictation.search.stringValue = q }
        dictationFollowsSearch()
    }

    /// After a search: keep a selection among what still matches (the first match otherwise).
    private func dictationFollowsSearch() {
        let m = dictation.model
        let ids = Set(m.filtered.map(\.id))
        if m.selection.isEmpty || !m.selection.isSubset(of: ids) { m.select(m.filtered.first?.id) }
    }

    /// New Item (BA-21): the sheet over the window; the item goes to the place on show (a project, the inbox), else
    /// the current project, and the list selects it once written.
    @objc func newItem() { openNewItem(nil) }

    /// …holding what ⌘V or a drop on the list brought (BA-52).
    func newItemHolding(_ prefill: NewItemSheet.Prefill) { openNewItem(prefill) }

    /// ⌘V in the window (the list or the sidebar has the keys; a text field pastes for itself, the detail page adds
    /// to its item): the clipboard's pictures, files or text as a new item in the place on show — the sheet a drop
    /// opens, holding them (↩ creates it; nothing is written before). Not rows or cards copied in Blurt itself.
    @objc func paste(_ sender: Any?) { paste(from: .general) }

    func paste(from pb: NSPasteboard) {
        let d = DropIn.clipboard(pb)
        emit(["event": "main_paste", "to": "new_item", "images": d.images.count, "files": d.files.count, "has_text": d.text != nil])
        guard !d.isEmpty else { return NSSound.beep() }
        newItem(from: d, in: dropTarget())
    }

    func dropTarget() -> String {
        switch model.scope {
        case .project(let id): return id
        case .inbox, .unassigned: return "inbox"
        default: return ProjectStore.shared.currentID ?? "inbox"
        }
    }

    /// A New Item sheet holding a drop from another app (v1.0.23): its pictures, its files (referenced; one in a
    /// temporary place is copied), its text; with only files, the first one's name is the title (↩ creates it).
    func newItem(from d: DropIn, in project: String) {
        var pre = d.text.map { NewItemSheet.Prefill(text: $0, images: d.images) } ?? NewItemSheet.Prefill(images: d.images)
        pre.files = d.files
        if pre.title.isEmpty, d.images.isEmpty, let f = d.files.first { pre.title = f.deletingPathExtension().lastPathComponent }
        openNewItem(pre, target: project)
    }

    /// Another app's drop on an item: added to it, no dialog; "Added to “X” · 2 pictures · Undo" (⌘Z too).
    func add(_ d: DropIn, to it: ItemRow) {
        var args = ["attach", it.fileURL.path]
        for u in d.images { args += ["--frame", u.path] }
        for u in d.files { args += [FilePlace.isTemporary(u) ? "--keep" : "--file", u.path] }
        if let t = d.text { args.append("--text=" + t) }       // (a text starting with "-" is still the value)
        attach(args, to: it, what: d.summary, cards: [])
    }

    /// Hanging cards dropped on an item: each one's picture (a file card: its file) and the notes, in the cards'
    /// order; the cards are used (Recently Taken), and Undo puts them back with the item as it was.
    func add(cards: [Shot], to it: ItemRow) {
        var args = ["attach", it.fileURL.path]
        var notes: [String] = []
        for s in cards {
            if let r = s.refURL { args += [FilePlace.isTemporary(r) ? "--keep" : "--file", r.path] }
            else if s.kind == .shot, let u = s.bestURL { args += ["--frame", u.path] }
            if let n = s.copyText { notes.append(n) }
        }
        if !notes.isEmpty { args.append("--text=" + notes.joined(separator: "\n\n")) }
        attach(args, to: it, what: TP("main.drop.cards", cards.count), cards: cards)
    }

    private func attach(_ args: [String], to it: ItemRow, what: String, cards: [Shot]) {
        let title = ItemListController.shortTitle(it)
        let name = T("main.drop.added_undo", title)
        let step = UndoStep<String>()
        emit(["event": "item_drop_add", "uid": it.uid, "args": args.count, "cards": cards.map(\.n)])
        writes.run { [weak self] in
            guard let self = self else { return }
            switch await Scripts.awaiting({ Scripts.call("items.py", args, timeout: 60, done: $0) }) {
            case .success(let o):
                step.value = (o["before"]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { String(data: $0, encoding: .utf8) }
                // ⌘Z (and the toast's Undo) once there is something to undo: the item as it was, the cards back
                self.register(name, step) { c, s in
                    guard let before = s.value else { return }
                    c.writes.run {
                        _ = await Scripts.awaiting({ Scripts.call("items.py", ["attach", it.fileURL.path, "--restore", before], timeout: 30, done: $0) })
                        for k in cards { snapper.putBack(k) }
                        c.wrote([it])
                    }
                }
                snapper.usedInItem(cards)
                self.wrote([it])
                self.reveal(uid: it.uid)
                appDelegate?.toast(T("main.drop.added", title, what), icon: .check, undo: self.undoToast(name))
            case .failure(let f):
                self.alert(T("main.drop.add_failed"), f.localized)
            }
        }
    }

    private func openNewItem(_ prefill: NewItemSheet.Prefill?, target given: String? = nil) {
        show()
        guard let w = window, w.attachedSheet == nil else { return }
        let target = given ?? dropTarget()
        let name = target == "inbox" ? T("project.inbox") : ProjectStore.shared.project(id: target)?.name ?? T("project.inbox")
        var sheet: NSWindow?
        let host = NSHostingController(rootView: NewItemSheet(target: target, targetName: name, prefill: prefill) { [weak self] uid in
            if let s = sheet { w.endSheet(s) }
            guard let self, let uid else { return }
            self.model.reload()
            self.reveal(uid: uid)
        })
        let s = NSWindow(contentViewController: host)
        // its name in the Window menu and for VoiceOver (an untitled window said "Untitled")
        s.title = T("main.new_item.title")
        s.setAccessibilityLabel(s.title)
        sheet = s
        w.beginSheet(s)
    }

    func reveal(uid: String) {
        show()
        guard let row = model.itemRow(uid: uid) else {
            // a link, notification or job for an item that was deleted or moved out of every store
            appDelegate?.toast(T("app.url.no_item"))
            return
        }
        model.text = ""
        list.heading.search.stringValue = ""
        // the place on show if it lists the item (with the filters that show it), else its project, else All Items
        func look(in s: Scope) -> Bool {
            model.scope = s
            model.kinds = []
            model.state = row.discarded ? "discarded" : nil
            model.reload()
            return model.row(of: uid) != nil
        }
        let was = here
        _ = look(in: model.scope) || look(in: row.projectID == "inbox" ? .unassigned : .project(row.projectID)) || look(in: .all)
        if model.scope != was.scope { noteVisit(was) }
        sidebar.select(model.scope)
        list.select(id: uid)
        window?.makeFirstResponder(list.table)
    }

    /// A capture batch: its items, with the whole batch in the detail to triage. false: not a batch the index or the
    /// jobs know (the window still comes up).
    @discardableResult
    func reveal(session: URL) -> Bool {
        show()
        // realpath, not resolvingSymlinksInPath: that drops /private from /private/tmp, and index.py keeps it
        let dir = FixWatcher.real(session.standardizedFileURL.path)
        if let s = (try? model.reader?.session(dir: dir)) ?? nil {
            go(.session(s.id))
            if s.itemCount > 0, !s.legacy { detail.show(session: s.url) }
            return true
        } else if let j = JobStore.shared.jobs.first(where: { $0.session.map { FixWatcher.real($0.path) } == dir }) {
            reveal(job: j.id)       // still being captured or processed: its progress
            return true
        }
        return false
    }

    func reveal(job: String) {
        show()
        guard let j = JobStore.shared.job(job) else {
            // a session whose record is gone (a v0.6 run, a removed job): say so rather than doing nothing
            appDelegate?.toast(T("main.toast.session_gone"))
            return
        }
        // listed here: as a job row, or as its recording's row (a recording's run is drawn as the recording)
        let listed = { [unowned self] in
            model.jobs.contains { $0.id == job } || model.recordings.contains { $0.state.job == job }
        }
        if !model.scope.showsJobs || !listed() {
            go(j.project.map { $0 == "inbox" ? .unassigned : .project($0) } ?? .unassigned)
            if !listed() { go(.inProgress) }
        }
        selectJob(job)
    }

    func reveal(project: String) {
        show()
        go(project == "inbox" ? .unassigned : .project(project))
    }

    func showInbox() {
        show()
        go(.inbox)
    }

    func becomeRegular() {
        if !testBackground { NSApp.setActivationPolicy(.regular) }
        NSApp.mainMenu = MainMenu.build()
    }

    // MARK: navigation

    /// Where the window is now.
    private var here: Visit {
        Visit(scope: model.scope, pane: model.scope == .settings ? MainActor.assumeIsolated { SettingsNavigator.shared.pane } : nil,
              selected: list.selectedIDs, job: shownJob)
    }

    /// The window is about to leave: Back comes here.
    private func noteVisit(_ v: Visit? = nil) {
        guard !travelling, restored else { return }
        visits.leave(v ?? here)
        window?.toolbar?.validateVisibleItems()
    }

    @objc func goBack() { travel { self.visits.back(from: self.here, where: self.canVisit) } }
    @objc func goForward() { travel { self.visits.forward(from: self.here, where: self.canVisit) } }

    /// Still there: its feature is on, its project listed.
    private func canVisit(_ v: Visit) -> Bool {
        if let c = v.scope.capability, !c.isOn { return false }
        if case .project(let p) = v.scope, model.project(id: p) == nil { return false }
        return v.pane?.shown ?? true
    }

    private func travel(_ step: () -> Visit?) {
        guard let v = step() else { return NSSound.beep() }
        travelling = true
        defer { travelling = false; window?.toolbar?.validateVisibleItems() }
        if let p = v.pane { MainActor.assumeIsolated { SettingsNavigator.shared.go(p) } }
        go(v.scope, resuming: v)
        emit(["event": "main_travel", "scope": v.scope.key, "pane": v.pane?.rawValue ?? NSNull()])
    }

    func go(_ s: Scope) { go(s, resuming: nil) }

    /// `resuming`: a place gone back to, with what was selected there; a place Settings was opened over is too.
    private func go(_ s: Scope, resuming v: Visit?) {
        guard s != model.scope || model.rowCount == 0 else { return }
        let v = v ?? (model.scope == .settings && parked?.scope == s ? parked : nil)
        if s != model.scope {
            noteVisit()
            parked = s == .settings ? here : nil
        }
        list.forgetSelection()        // a new place starts at its first row
        shownJob = nil
        focusBanner(nil)
        model.scope = s
        if s.isTable { roomForTable() }
        model.reload()
        sidebar.select(s)
        if s == .dictation {
            list.table.deselectAll(nil)      // nothing of the items is acted on from here (the Item menu, the palette)
            dictation.model.selectFirstIfNone()
            focusList()
            return
        }
        if s.isPage {
            list.table.deselectAll(nil)
            focusList()
            return
        }
        if let v {                    // as it was: the same rows selected, the same recording shown
            list.reload(keep: v.selected)
            if let j = v.job, JobStore.shared.job(j) != nil { return selectJob(j) }
        }
        if list.table.selectedRow < 0, model.rowCount > 0 { list.table.selectRowIndexes([0], byExtendingSelection: false) }
        list.scrollToStart()
        listSelectionChanged()
    }

    func sidebarSelected(_ s: Scope) { go(s) }

    /// The full table wants ~760 pt: take it from the detail column while that keeps its minimum.
    func roomForTable() {
        let sv = split.splitView
        let items = split.splitViewItems
        guard items.count == 3, !items[2].isCollapsed else { return }
        let list = sv.convert(items[1].viewController.view.bounds, from: items[1].viewController.view)
        let detail = items[2].viewController.view.frame
        let want: CGFloat = 760, minDetail: CGFloat = 400
        guard list.width < want, detail.width > minDetail else { return }
        let give = min(want - list.width, detail.width - minDetail)
        sv.setPosition(list.maxX + give, ofDividerAt: 1)
    }

    func updateTitle() {
        defer {
            list.heading.set(title: window?.title ?? "", counts: window?.subtitle ?? "")
            // a session's page lists what one recording made: items are added in a place, not into a recording
            if case .session = model.scope { list.heading.add.isHidden = true } else { list.heading.add.isHidden = false }
            syncListControls()
        }
        let q = model.text.trimmingCharacters(in: .whitespaces)
        // a search is a mode of its own: the heading says what it looks for, the counts how much of the place it found
        window?.title = q.isEmpty || model.scope.isPage ? model.scopeTitle : T("main.search.title", q)
        if model.scope == .dictation {
            window?.subtitle = page?.subtitle ?? ""          // the page's one count, following its tab and search
            return
        }
        if model.scope.isPage {
            window?.subtitle = ""
            return
        }
        window?.subtitle = listSubtitle
    }

    /// What the heading says beside the place's name: nothing while the empty state speaks; "Updating…" over a rescan;
    /// "12 of 52" (and where) while a search or a filter narrows the place; the Inbox's "3 new · 2 to verify"; a
    /// project's count, and that it is the current one (where new captures go) — the one mark of it everywhere.
    var listSubtitle: String {
        // nothing listed, or no rows: the empty state speaks
        if model.indexState != .ready || model.rowCount == 0 { return "" }
        if model.rescanning { return T("main.updating") }
        let searching = !model.text.trimmingCharacters(in: .whitespaces).isEmpty
        if model.filtered {
            let of = T("main.items.of", Loc.number(model.rowCount), Loc.number(model.placeTotal))
            return searching ? T("main.items.of_in", of, model.scopeTitle) : of
        }
        if model.scope == .inbox { return needsYou }
        if case .project(let p) = model.scope, ProjectStore.shared.currentID == p {
            return T("main.project.current_count", TP("main.items.count", model.rowCount))
        }
        return TP("main.items.count", model.rowCount)
    }

    /// An empty place (no rows, no search or filter emptied it) or nothing listed yet: the detail column steps aside, so
    /// the empty state is the window's one focus; it comes back at its width with the first row (or a job shown). A
    /// detail the user hides or shows (⌥⌘I) is theirs.
    private(set) var foldedForEmpty = false
    func forgetFold() { foldedForEmpty = false }
    private var detailWidthBeforeFold = 0.0
    func fitDetailToPlace() {
        let items = split.splitViewItems
        guard items.count == 3 else { return }
        let d = items[2]
        // the Dictation page folds its own detail (its Settings tab, an empty history): it decides, in the same pass —
        // unfolding here first and letting it fold again a moment later drew one frame with the narrow list column
        // (the page's centred settings jumping from the left; 2026-12-12)
        // and what it folded comes back with the next place that wants the detail (below), not on its way out
        if model.scope == .dictation {
            dictation.syncDetailColumn()
            foldedForEmpty = d.isCollapsed
            return
        }
        // a full page (Home, Cards, Settings…) has the whole content area; the items' empty states too
        let fold = model.scope.isPage || (shownJob == nil && (model.placeIsEmpty || model.nothingListed))
        if fold, !d.isCollapsed {
            detailWidthBeforeFold = Double(d.viewController.view.frame.width)
            foldedForEmpty = true
            d.isCollapsed = true
        } else if !fold, foldedForEmpty {
            foldedForEmpty = false
            d.isCollapsed = false
        }
    }

    /// Settings needs its navigation and a readable page beside it: in a narrow window the sidebar steps aside (its
    /// button brings it back, and then it stays), and it returns with a wider window or another page.
    func fitSidebar() {
        let side = split.splitViewItems[0]
        guard let w = window, restored else { return }
        if sidebarFolded != nil, !side.isCollapsed { sidebarFolded = nil; sidebarKept = true }       // the user's own doing
        let width = sidebarFolded ?? (side.isCollapsed ? SidebarController.minimumWidth : sidebar.view.frame.width)
        let narrow = model.scope == .settings && w.frame.width < width + SettingsScreen.navWidth + SettingsScreen.pageWidth
        if !narrow { sidebarKept = false }
        if narrow, !side.isCollapsed, !sidebarKept {
            sidebarFolded = sidebar.view.frame.width
            side.isCollapsed = true
        } else if !narrow, let was = sidebarFolded {
            sidebarFolded = nil
            side.isCollapsed = false
            split.splitView.layoutSubtreeIfNeeded()
            split.splitView.setPosition(was, ofDividerAt: 0)
        }
    }

    /// The detail stays blank (no placeholder pointing at rows that aren't there) while the list has no rows or there
    /// is nothing listed at all: the list's empty state is the window's one focus.
    var quietDetail: Bool { model.isEmptyWorld || model.nothingListed || model.rowCount == 0 }

    /// The Dictation page's title in the toolbar (the item places have the list's heading instead).

    /// The inbox's subtitle (K3): "3 new · 2 to verify" under the title "Inbox" — the same words as the menu bar
    /// menu's rows; a zero part left out; nothing when both are zero (the empty state says it).
    var needsYou: String {
        let c = model.counts
        return [c.new > 0 ? T("main.inbox.new", c.new) : nil, c.toVerify > 0 ? T("main.inbox.verify", c.toVerify) : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    func jobsChanged(_ changed: [Job]) {
        model.reloadJobs()
        detail.refreshBanner(projects: model.projects)
        if let id = shownJob, let j = JobStore.shared.job(id) {
            detail.show(job: j, projectName: j.project.flatMap { ProjectStore.shared.project(id: $0) }?.name)
        }
    }

    // MARK: ItemListActions

    func listSelectionChanged() {
        let items = list.selectedItems
        if !items.isEmpty { shownJob = nil; list.jobs.selected = nil; list.recordings.selected = nil; if focusedBanner != nil { focusBanner(nil) } }
        if shownJob != nil { return }
        if items.count == 1, let it = items.first {
            detail.show(item: it, projects: model.projects)
        } else if items.count > 1 {
            showSelectionSummary()
        } else {
            detail.showNothing(quiet: quietDetail)
        }
        scheduleSave()
    }

    // MARK: several selected (SelectionView)

    func showSelectionSummary() {
        let items = list.selectedItems
        guard items.count > 1 else { return }
        detail.showSelection(items, plan: selectionPlan(items))
    }

    /// What the selection summary offers. Inline: Hand Off (copy the instruction for your own agent), Move to
    /// Project… and the one state action that moves the batch on (Keep for new items, Mark as Done for those in work,
    /// Reopen / Restore for closed ones); everything else in ⋯ — the same entries the state menu and the Item menu
    /// have. Hand Off is the primary when it can go; otherwise the way out of what blocks it (Restore), with the reason
    /// on one line under the buttons.
    func selectionPlan(_ items: [ItemRow]) -> SelectionPlan {
        var p = SelectionPlan()
        let writable = Scripts.canWrite && items.contains { !$0.readOnly }
        let why = handOffBlocker(items)
        let n = items.count
        let handOff = SelectionPlan.Action(
            id: "hand_off", title: T("main.selection.hand_off"),
            tip: why ?? TP("main.selection.hand_off.tip", n),
            enabled: why == nil && writable)
        let move = SelectionPlan.Action(id: "move", title: T("main.selection.move"), tip: TP("main.selection.move.tip", n),
                                        enabled: writable)
        let states = writable ? StateMenu.actions(for: items, canHandOff: false) : []
        let way = why != nil && states.contains("restore") && items.allSatisfy(\.discarded) ? "restore" : nil
        let state = way ?? states.first { $0 != "discard" }
        p.actions = [handOff, move]
        if let a = state {
            let valid = StateMenu.valid(a, items).count
            let title = StateMenu.title(a) + (valid < n ? " (\(Loc.number(valid)))" : "")
            let (k, mods) = StateMenu.key(a)
            let key = k.isEmpty ? "" : " (\(mods.contains(.command) ? "⌘" : "")\(k == "\u{8}" ? "⌫" : k.uppercased()))"
            p.actions.append(.init(id: a, title: title, tip: StateMenu.hint(a, items) + key))
        }
        p.primary = handOff.enabled ? "hand_off" : way
        if let w = why, writable { p.blocked = w }       // under the buttons: why Hand Off is off
        // the primary leads the row
        if let pr = p.primary, let i = p.actions.firstIndex(where: { $0.id == pr }) { p.actions.insert(p.actions.remove(at: i), at: 0) }
        p.more = selectionMoreMenu(items, inline: Set(p.actions.map(\.id)), states: states)
        return p
    }

    /// ⋯: the state actions not inline (StateMenu's entries, "(n)" where they apply to some), then the Item menu's
    /// actions without the two already inline (Hand Off, Move to Project).
    func selectionMoreMenu(_ items: [ItemRow], inline: Set<String>, states: [String]) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = true
        let rest = states.filter { !inline.contains($0) }
        for a in rest {
            if a == "discard", !m.items.isEmpty { m.addItem(.separator()) }
            m.addItem(StateMenu.item(a, items: items, selector: #selector(mState(_:)), target: self))
        }
        if !rest.isEmpty { m.addItem(.separator()) }
        itemActions(into: m, items: items, inSelection: true)
        return m
    }

    func selectionAction(_ id: String, from v: NSView) {
        let items = list.selectedItems
        switch id {
        case "hand_off": handOffSelection()
        case "move": pickProject(from: v)
        default: apply(id, to: items)
        }
    }

    func deselect(uid: String) {
        guard let row = model.row(of: uid) else { return }
        list.table.deselectRow(row)
    }

    /// The rows above the list from the keyboard (micro 15): the "Unfiled captures" banner, then the running jobs. ↑ on the first item goes to the last of them, ↑ / ↓ walk them (the detail
    /// shows a job, as a click does), ↓ from the last one is the first item again; ↩ on a banner opens what it opens.
    func stepJobs(_ d: Int, fromRow row: Int) -> Bool {
        var tops: [String] = []
        if !list.captures.isHidden { tops.append("banner:captures") }
        tops += model.jobs.map(\.id)
        switch TopRows.step(tops, current: focusedBanner.map { "banner:" + $0 } ?? shownJob, by: d, fromRow: row, hasItems: model.rowCount > 0) {
        case .pass: return false
        case .beep: NSSound.beep()
        case .firstItem:
            focusBanner(nil)
            list.table.selectRowIndexes([0], byExtendingSelection: false)
            list.table.scrollRowToVisible(0)
        case .row(let id) where id.hasPrefix("banner:"):
            focusBanner(String(id.dropFirst("banner:".count)))
        case .row(let id):
            focusBanner(nil)
            selectJob(id)
        }
        return true
    }

    /// The banner the keyboard cursor is on ("captures"), drawn selected like a job row.
    private(set) var focusedBanner: String?
    func focusBanner(_ name: String?) {
        if name != nil {
            list.table.deselectAll(nil)
            shownJob = nil
            list.jobs.selected = nil; list.recordings.selected = nil
        }
        focusedBanner = name
        list.captures.selected = name == "captures"
    }

    func selectJob(_ id: String) {
        guard let j = JobStore.shared.job(id) else { return }
        if focusedBanner != nil { focusBanner(nil) }
        list.table.deselectAll(nil)
        shownJob = id
        list.jobs.selected = id
        list.recordings.selected = id
        detail.show(job: j, projectName: j.project.flatMap { ProjectStore.shared.project(id: $0) }?.name)
        fitDetailToPlace()          // a job shown over an empty place brings the detail back
    }

    /// ↩: into the detail, the caret at the end of its title (E renames in the row instead).
    func openSelection() {
        if focusedBanner == "captures" { list.captures.onClick?(); return }
        // ↩ on a list with no rows: the empty state's primary (Open Folder…, Record, Locate Folder…)
        if model.rowCount == 0, list.empty.pressPrimary() { return }
        guard !detail.web.isHidden else { return }
        window?.makeFirstResponder(detail.web)
        detail.web.evaluateJavaScript("window.blurtReview && window.blurtReview.focusTitle && window.blurtReview.focusTitle()")
    }

    /// ⌘↩, Hand Off: the instruction for your own agent on the clipboard (handoff.py --to external --mark); ⇧⌘C,
    /// Copy Full Text: the whole note. Both say why when the selection can't go, with the way out.
    func handOffSelection() { handOffSelection(what: "instruction") }
    func handOffSelection(what: String) {
        let items = list.selectedItems
        guard !items.isEmpty else { NSSound.beep(); return }
        if let why = handOffBlocker(items) {
            NSSound.beep()
            // the way out: open the file that can't be read, or Restore what was discarded
            let f = items.first(where: \.unreadable)?.fileURL
            let way: (String, () -> Void)? = f.map { u in (T("main.unreadable.open"), { NSWorkspace.shared.open(u) }) }
                ?? (StateMenu.valid("restore", items).isEmpty ? nil : (StateMenu.title("restore"), { [weak self] in self?.apply("restore", to: items) }))
            emit(["event": "handoff_blocked", "why": why])
            if let island = AppEnvironment.island {
                island.toast(why, actionTitle: way?.0, action: way?.1)
            } else {
                appDelegate?.toast(why)
            }
            return
        }
        handOff(uids: items.map(\.uid), what: what) { _ in }
    }

    func renameSelection() {
        // in place, in the row (micro 1): no sheet; Return / Tab / a click away commits, Esc reverts
        let sel = list.selectedItems
        guard sel.count == 1, let it = sel.first, !it.readOnly, Scripts.canWrite else { NSSound.beep(); return }
        window?.makeFirstResponder(list.table)
        if !list.beginRename(commit: { [weak self] it, t in self?.edit([it], ["title": t]) }) { NSSound.beep() }
    }

    func setKind(_ kind: String) { edit(list.selectedItems.filter { $0.kind != kind }, ["kind": kind]) }

    // MARK: state (K3)

    /// An action on the items it is valid for (the others are left alone). Hand off copies the instruction for your
    /// own agent; the rest go to items.py state.
    func apply(_ action: String, to items: [ItemRow]) {
        let ok = StateMenu.valid(action, items)
        guard !ok.isEmpty else { NSSound.beep(); return }
        if action == "hand_off" { return handOff(uids: ok.map(\.uid), what: "instruction") { _ in } }
        guard Scripts.canWrite else { return alert(T("main.error.cant_edit"), T("main.error.no_scripts")) }
        // shown at once (the row takes its new state, or leaves a place that no longer lists it); the index agrees a
        // moment later, or puts it back if the write failed
        if action != "restore" {
            model.optimistic(states: Dictionary(ok.compactMap { it in Lifecycle.target(of: action, state: it.state).map { (it.uid, $0) } },
                                                uniquingKeysWith: { a, _ in a }))
        }
        apply(action, uids: ok.map(\.uid), redoing: false)
    }

    /// The write itself. Its ⌘Z is on the window's stack at once — in the key press or click that asked for it (or
    /// inside the ⇧⌘Z that redoes it) — so a quick ⌘Z takes back this step, never an older one. The script runs after
    /// whatever this window is still writing (writes), against the items as they are by then; a failure takes the
    /// step off again. `redoing`: ⇧⌘Z (no toast).
    private func apply(_ action: String, uids: [String], redoing: Bool) {
        let step = UndoStep<[(String, String)]>()
        register(StateMenu.title(action), step) { c, s in c.undoState(action, uids: uids, s) }
        writes.run { [weak self] in
            guard let self = self else { return }
            let items = StateMenu.valid(action, self.model.items(uids: uids))
            guard !items.isEmpty else { return self.drop(step) }
            step.value = items.map { ($0.uid, $0.state) }
            step.after = Dictionary(items.compactMap { it in Lifecycle.target(of: action, state: it.state).map { (it.uid, $0) } },
                                    uniquingKeysWith: { a, _ in a })
            switch await Scripts.awaiting({ Scripts.state(items.map(\.uid), action: action, done: $0) }) {
            case .success:
                self.wrote(items)
                guard !redoing else { return }
                // where it went, and the way back — the row may just have left the list (like the review page's toast)
                let to = StateMenu.target(action, items)
                let what = items.count == 1 ? items[0].itemID : TP("main.items.count", items.count)
                appDelegate?.toast(T("main.state.toast", Look.stateName(to), what),
                                   icon: ["todo", "done"].contains(to) ? .check : nil, undo: self.undoToast(StateMenu.title(action)))
            case .failure(let f):
                self.drop(step)
                self.model.reload()            // the optimistic state goes: the index has the truth
                self.alert(T("main.error.save_title"), f.localized)
            }
        }
    }

    /// Why a key does nothing for the selection: a discarded item has to be restored first; otherwise the state's
    /// own menu (S) has what can be done from there.
    func notHere(_ key: String, _ items: [ItemRow]) -> String? {
        if !items.isEmpty, items.allSatisfy(\.unreadable) { return T("main.unreadable.fix_first") }
        switch Lifecycle.refusal(forKey: key, states: items.filter { !$0.readOnly }.map(\.state)) {
        case .discarded: return T("main.state.restore_first")
        case .state(let s): return T("main.state.not_here", s.map(Look.stateName) ?? T("main.state.these"))
        case nil: return nil
        }
    }

    /// ⌘Z after a state action (A D R W X ⌫, the ring, the menus): each item back to the state it had, through
    /// items.py's --undo (the user taking back their own change); ⇧⌘Z does the action again. Runs after the action's
    /// own write (step holds what it changed).
    private func undoState(_ action: String, uids: [String], _ step: UndoStep<[(String, String)]>) {
        let redo = UndoStep<Void>()
        register(StateMenu.title(action), redo) { c, _ in c.apply(action, uids: uids, redoing: true) }
        undoStates(step, redo: redo)
    }

    /// Each item back to the state it had before the step — only while it is still in the state the step left it in
    /// (`step.after`): an item an agent has reported on since keeps that report (items.py --from-state), and a toast
    /// says which ones weren't taken back.
    private func undoStates(_ step: UndoStep<[(String, String)]>, redo: UndoStep<Void>?) {
        writes.run { [weak self] in
            guard let self = self, let before = step.value else { return }      // the action never ran: nothing to take back
            var kept: [String] = []
            for (key, group) in Dictionary(grouping: before, by: { [$0.1, step.after[$0.0] ?? ""] }) {
                let ids = group.map(\.0)
                switch await Scripts.awaiting({ Scripts.undoState(ids, to: key[0], from: key[1].isEmpty ? nil : key[1], done: $0) }) {
                case .success(let o):
                    kept += (o["kept"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
                    self.wrote(self.model.items(uids: ids))
                    self.model.reloadAll()                  // back in this list (a discard undone): selected again
                    if ids.contains(where: { self.model.row(of: $0) != nil }) { self.list.reload(keep: ids) }
                case .failure(let f):
                    if let r = redo { self.drop(r) }
                    self.alert(T("main.error.save_title"), f.localized)
                }
            }
            if !kept.isEmpty { appDelegate?.toast(T("main.undo.kept", Loc.list(kept))) }
        }
    }

    /// One step on the window's undo stack, registered now; `step` carries what its write found (filled in by the
    /// write, read by the undo — which runs after it, in writes).
    /// NSUndoManager doesn't retain its targets: the handler holds the step, so it lives exactly as long as the step
    /// is on the stack.
    private func register<V>(_ name: String, _ step: UndoStep<V>, _ undo: @escaping (MainWindowController, UndoStep<V>) -> Void) {
        guard let um = window?.undoManager else { return }
        um.registerUndo(withTarget: step) { [weak self] _ in if let c = self { undo(c, step) } }
        um.setActionName(name)
    }
    /// A step whose write failed (or found nothing to do) leaves the stack: ⌘Z goes to the one before it.
    private func drop(_ step: AnyObject) { window?.undoManager?.removeAllActions(withTarget: step) }

    func applyState(_ action: String, uids: [String]) { apply(action, to: model.items(uids: uids)) }

    /// A list key (A, D, R, W, X / ⌫) on the selection: each item gets what the key means from its own state — R sends
    /// back what is waiting to be verified and reopens what is done in the same press.
    func act(key: String) {
        let byAction = Dictionary(grouping: list.selectedItems.filter { !$0.readOnly }) { Lifecycle.action(forKey: key, state: $0.state) ?? "" }
        let runs = byAction.filter { !$0.key.isEmpty }
        guard !runs.isEmpty else {
            NSSound.beep()
            if let why = notHere(key, list.selectedItems) { appDelegate?.toast(why) }
            return
        }
        for a in Lifecycle.actions where runs[a] != nil { apply(a, to: runs[a]!) }
    }

    /// The state menu of the selection, under a row's ring (S, or a click on the ring).
    func showStateMenu(row: Int?, from view: NSView?) {
        let items = list.selectedItems
        guard !items.isEmpty, Scripts.canWrite else { NSSound.beep(); return }
        let m = StateMenu.menu(for: items, canHandOff: true, selector: #selector(mState(_:)), target: self)
        guard !m.items.isEmpty else { NSSound.beep(); return }
        if let r = row ?? list.table.selectedRowIndexes.first, let v = view ?? list.ringView(row: r), v.window != nil {
            StateMenu.popUp(m, from: v, in: list.table, row: r)
        } else if let r = row ?? list.table.selectedRowIndexes.first {
            let rect = list.table.rect(ofRow: r)
            m.popUp(positioning: nil, at: NSPoint(x: rect.minX + 40, y: rect.maxY), in: list.table)
        }
    }

    @objc func mState(_ i: NSMenuItem) {
        guard let a = i.representedObject as? String else { return }
        if a == "back" { act(key: "r") } else { apply(a, to: list.selectedItems) }
    }
    @objc func mStateMenu() { showStateMenu(row: list.table.selectedRowIndexes.first, from: nil) }

    /// User edits = items.py user-ops by uid, per project (the same ops the review component sends).
    func edit(_ items: [ItemRow], _ set: [String: Any]) {
        let items = items.filter { !$0.readOnly }
        guard !items.isEmpty else { return }
        guard Scripts.canWrite else { return alert(T("main.error.cant_edit"), T("main.error.no_scripts")) }
        // ⌘Z: each item's old title / kind back (registered now, so inside an undo it becomes the redo)
        let olds = items.map { it in (it.uid, set.keys.reduce(into: [String: Any]()) { d, k in
            switch k { case "title": d[k] = it.title; case "kind": d[k] = it.kind; default: break }
        }) }
        if let um = window?.undoManager, olds.allSatisfy({ $0.1.count == set.count }) {
            um.registerUndo(withTarget: self) { c in for (uid, old) in olds { c.edit(c.model.items(uids: [uid]), old) } }
            um.setActionName(set.keys.contains("title") ? T("main.menu.rename").replacingOccurrences(of: "…", with: "") : T("main.undo.kind"))
        }
        for (p, group) in Dictionary(grouping: items, by: \.projectID) {
            let ops: [[String: Any]] = group.map { ["op": "set", "id": $0.uid, "set": set, "unset": [] as [String]] }
            writes.run { [weak self] in
                let r = await Scripts.awaiting({ Scripts.userOps(["--project", p], ops, done: $0) })
                if case .failure(let f) = r { self?.alert(T("main.error.save_title"), f.localized) }
                self?.wrote(group)
            }
        }
    }

    /// After a write: make sure the index catches up even when items.py couldn't update it in-process; the detail page
    /// re-reads its doc in place (its scroll, media and caret stay) — an item that moved elsewhere is shown again
    /// from there by the model's reload (WebHostController.refresh(item:)).
    func wrote(_ items: [ItemRow]) {
        Scripts.indexUpdate(items.map(\.fileURL))
        detail.pollNow()
    }

    func copyPaths() {
        let paths = list.selectedItems.map { $0.primaryFrame.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? $0.fileURL.path }
        guard !paths.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(paths.map { URL(fileURLWithPath: $0) as NSURL })
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
    }

    /// ⌘F, / and Find: the search field at the top of the list on show (its text selected, to type over). A list with
    /// none showing (an empty place, the Dictation page's Words and Lab) has nothing to search: a beep.
    func focusSearch() {
        guard let f = searchField, f.window != nil, !f.isHiddenOrHasHiddenAncestor, f.isEnabled else { return NSSound.beep() }
        window?.makeFirstResponder(f)
        f.currentEditor()?.selectAll(nil)
    }

    func emptyAction(_ tag: Int) {
        switch tag {
        case 1: model.scan()
        case 2: clearFilters()
        case 3: record()
        case 4: snap()
        case 5: openFolder()
        case 6: if case .project(let p) = model.scope { useProject(p) }
        case 7: if case .project(let p) = model.scope { locateFolder(p) }
        case 8: list.elsewhereUID.map(reveal(uid:))
        case 9: go(.all)                // the search stays: the same words over every item
        case 10: if case .project(let p) = model.scope { removeProject(p) }
        case 11: go(.inbox)
        default: break
        }
    }

    /// A project whose folder is gone: pick where it is now (MissingFolder.ask, the island's Locate… too). Only a
    /// folder that holds this project's store is taken (the panel refuses another), and opening it is the same project
    /// again (projects.py add relocates a store whose registered folder has disappeared); the index follows.
    func locateFolder(_ id: String) {
        guard let p = model.project(id: id) else { return }
        MissingFolder.ask(id: p.id, name: p.name, path: p.path, on: window) { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .found(let f):
                self.model.reloadSidebar()
                self.reveal(project: f.id)
            case .failed(let why):
                self.alert(T("main.open.failed", p.name), why)
            }
        }
    }

    func clearFilters() {
        model.kinds = []; model.state = nil; model.text = ""
        list.heading.search.stringValue = ""
        model.reload()
        list.scrollToStart()
    }

    func showShortcuts() { ShortcutsSheet.show(on: window) }

    // MARK: projects

    @objc func openFolder() { pickFolder(then: nil) }

    /// `then` (the Move popover's Open Folder…): one folder, and what to do with its project once it is open.
    func pickFolder(then: ((Project) -> Void)?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = then == nil
        panel.canCreateDirectories = true
        panel.prompt = T("main.open.prompt")
        panel.message = T("main.open.message")
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            guard r == .OK else { return }
            self?.openFolders(panel.urls, then: then)
        }
        if let w = window, w.isVisible { panel.beginSheetModal(for: w, completionHandler: done) } else { activateApp(); done(panel.runModal()) }
    }

    /// Registers the folders as projects (projects.py add) and shows the last one (or hands it to `then`).
    func openFolders(_ urls: [URL]) { openFolders(urls, then: nil) }

    func openFolders(_ urls: [URL], then: ((Project) -> Void)?) {
        Task { @MainActor in
            var last: Project?
            let known = Set(ProjectStore.shared.projects.map(\.id))
            for u in urls {
                do { last = try await ProjectStore.shared.open(folder: u) }
                catch { alert(T("main.open.failed", u.lastPathComponent), peopleText(error, context: "open folder")) }
            }
            if let p = last {
                model.reloadSidebar()
                if let then = then { then(p) } else { reveal(project: p.id) }
                // a new project says so, with the key its items get, and Rename right there (the sidebar keeps its
                // order: it is the one selected)
                if !known.contains(p.id) {
                    AppEnvironment.island?.toast(T("main.open.added", p.name, p.key), key: "project-added", icon: .check,
                                                 seconds: 6, actionTitle: T("main.open.rename")) { [weak self] in
                        guard let self = self else { return }
                        self.reveal(project: p.id)
                        _ = self.sidebar.renameSelected()
                    }
                }
            }
        }
    }

    /// Items to a project (or "inbox" = Unassigned), as the user's choice (items.py move --by user) — from the toolbar,
    /// the menus, the palette, a drop on the sidebar or the banner's suggestion. ⌘Z (or the toast's Undo) sends each
    /// item back to the project it came from, with its old id. The step is on the stack at once; the move runs in
    /// writes, after anything still being written.
    func move(uids: [String], to project: String) {
        guard model.items(uids: uids).contains(where: { $0.projectID != project && !$0.readOnly }) else { return }
        move(uids: uids, to: project, toast: true)
    }

    /// `toast`: false for ⇧⌘Z.
    private func move(uids: [String], to project: String, toast: Bool) {
        let step = UndoStep<[(uid: String, project: String)]>()
        register(moveUndoName(project), step) { c, s in c.undoMove(uids: uids, to: project, s) }
        writes.run { [weak self] in
            guard let self = self else { return }
            let items = self.model.items(uids: uids).filter { $0.projectID != project && !$0.readOnly }
            guard !items.isEmpty else { return self.drop(step) }
            step.value = items.map { (uid: $0.uid, project: $0.projectID) }
            switch await Scripts.awaiting({ Scripts.move(items.map(\.uid), to: project, done: $0) }) {
            case .success(let o):
                let n = (o["moved"] as? [Any])?.count ?? items.count
                self.wrote(items)
                if toast {
                    appDelegate?.toast(TP("main.move.done", n, Self.projectName(project)), icon: .check, undo: self.undoToast(self.moveUndoName(project)))
                }
            case .failure(let f):
                self.drop(step)
                self.alert(T("main.move.failed"), f.localized)
            }
        }
    }

    static func projectName(_ id: String) -> String {
        id == "inbox" ? T("project.inbox") : ProjectStore.shared.project(id: id)?.name ?? T("main.project.removed_name")
    }
    private func moveUndoName(_ project: String) -> String { T("main.move.undo_name", Self.projectName(project)) }

    /// ⌘Z: each item back where it was (after the move itself has been written); ⇧⌘Z moves them again.
    private func undoMove(uids: [String], to project: String, _ step: UndoStep<[(uid: String, project: String)]>) {
        let redo = UndoStep<Void>()
        register(moveUndoName(project), redo) { c, _ in c.move(uids: uids, to: project, toast: false) }
        writes.run { [weak self] in
            guard let self = self, let before = step.value else { return }
            for back in MoveBack.plan(before, movedTo: project) {
                let rows = self.model.items(uids: back.uids)
                switch await Scripts.awaiting({ Scripts.move(back.uids, to: back.project, done: $0) }) {
                case .success:
                    self.wrote(rows)
                    // back in this list (moved out of the project on show): selected again
                    self.model.reloadAll()
                    if back.uids.contains(where: { self.model.row(of: $0) != nil }) { self.list.reload(keep: back.uids) }
                case .failure(let f):
                    self.drop(redo)
                    self.alert(T("main.move.failed"), f.localized)
                }
            }
        }
    }

    /// A toast's Undo: the window's ⌘Z, as long as the step it names is still the one ⌘Z would take back.
    func undoToast(_ name: String) -> () -> Void {
        { [weak self] in
            guard let um = self?.window?.undoManager, um.canUndo, um.undoActionName == name else { NSSound.beep(); return }
            um.undo()
        }
    }

    func projectSettings(_ id: String) {
        guard let p = ProjectStore.shared.project(id: id), !p.isInbox, let w = window else { return }
        ProjectSettingsSheet.show(p, on: w) { [weak self] patch in
            self?.writes.run { [weak self] in
                do { try await ProjectStore.shared.update(id, patch) }
                catch { self?.alert(T("main.project.save_failed"), Self.projectFailure(error)) }
            }
        }
    }

    /// What to tell the user when projects.py said no: its code's own sentence (K10), never the code or an id.
    static func projectFailure(_ error: Error) -> String {
        (error as? ProjectError).map { Scripts.Failure(code: $0.code, message: "\($0)").localized } ?? T("main.error.generic")
    }

    /// Remove from Blurt: at once, no question (micro 9) — the folder and its items stay where they are, and Undo
    /// (⌘Z, the toast) puts the project back exactly as it was (projects.py restore: name, key, settings, its place in
    /// the list, current or not). On the stack at once; the write runs in writes.
    func removeProject(_ id: String) {
        guard ProjectStore.shared.project(id: id) != nil else { return }
        let name = T("main.project.remove.undo_name")
        let step = UndoStep<[String: Any]>()
        register(name, step) { c, s in c.restoreProject(id, s, name: name) }
        writes.run { [weak self] in
            guard let self = self else { return }
            guard let p = ProjectStore.shared.project(id: id) else { return self.drop(step) }
            do {
                let removed = try await ProjectStore.shared.remove(id)
                guard !removed.isEmpty else { return self.drop(step) }
                step.value = removed
                self.model.filters.forget(Scope.project(id).key)
                if self.model.scope == .project(id) { self.go(.inbox) }
                appDelegate?.toast(T("main.project.removed", p.name), undo: self.undoToast(name))
            } catch {
                self.drop(step)
                self.alert(T("main.project.save_failed"), Self.projectFailure(error))
            }
        }
    }

    private func restoreProject(_ id: String, _ step: UndoStep<[String: Any]>, name: String) {
        let redo = UndoStep<Void>()
        register(name, redo) { c, _ in c.removeProject(id) }      // ⇧⌘Z removes it again
        writes.run { [weak self] in
            guard let self = self, let removed = step.value else { return }
            do {
                try await ProjectStore.shared.restore(removed)
                self.model.reloadSidebar()
                self.reveal(project: id)
            } catch {
                self.drop(redo)
                self.alert(T("main.project.save_failed"), Self.projectFailure(error))
            }
        }
    }

    /// A project's name typed in place in the sidebar; ⌘Z puts the old one back.
    func renameProject(_ id: String, to name: String) {
        guard let old = ProjectStore.shared.project(id: id)?.name, old != name else { return }
        renameProject(id, resolve: { name })
    }

    /// `resolve`: the new name, read when the write runs (an undo's is the name its rename found).
    private func renameProject(_ id: String, resolve: @escaping () -> String?) {
        let step = UndoStep<String>()
        register(T("main.project.rename.undo_name"), step) { c, s in c.renameProject(id, resolve: { s.value }) }
        writes.run { [weak self] in
            guard let self = self else { return }
            guard let name = resolve(), let old = ProjectStore.shared.project(id: id)?.name, old != name else { return self.drop(step) }
            step.value = old
            do { try await ProjectStore.shared.update(id, ["name": name]) }
            catch {
                self.drop(step)
                self.alert(T("main.project.save_failed"), Self.projectFailure(error))
            }
        }
    }

    /// The projects dragged into a new order (⌘5–⌘9 follow it); ⌘Z puts the old order back.
    func reorderProjects(_ ids: [String]) {
        guard ProjectStore.shared.ordered.map(\.id) != ids else { return }
        reorderProjects(resolve: { ids })
    }

    private func reorderProjects(resolve: @escaping () -> [String]?) {
        let step = UndoStep<[String]>()
        register(T("main.project.reorder.undo_name"), step) { c, s in c.reorderProjects(resolve: { s.value }) }
        writes.run { [weak self] in
            guard let self = self else { return }
            let old = ProjectStore.shared.ordered.map(\.id)
            // the order as it is by now: a project removed meanwhile drops out, one added stays where it is
            guard let want = resolve().map({ ProjectStore.reconciled($0, with: old) }), want != old else { return self.drop(step) }
            step.value = old
            do { try await ProjectStore.shared.order(want) }
            catch {
                self.drop(step)
                self.alert(T("main.project.save_failed"), Self.projectFailure(error))
            }
        }
    }

    /// The project on show (the menu bar's Project menu acts on it).
    var shownProject: String? {
        if case .project(let p) = model.scope, model.project(id: p)?.registered == true { return p }
        return nil
    }
    @objc func mRenameShownProject() {
        guard let p = shownProject else { return }
        sidebar.select(.project(p))
        window?.makeFirstResponder(sidebar.outline)
        sidebar.renameSelected()
    }
    @objc func mShownProjectSettings() { shownProject.map(projectSettings) }
    @objc func mUseShownProject() {
        guard let p = shownProject else { return }
        useProject(ProjectStore.shared.currentID == p ? nil : p)
    }
    @objc func mRevealShownProject() { shownProject.flatMap { model.project(id: $0) }.map { NSWorkspace.shared.activateFileViewerSelecting([$0.path]) } }
    @objc func mRemoveShownProject() { shownProject.map(removeProject) }
    /// Pin to Top / Unpin (the sidebar's project menu): ⌘Z puts it back.
    @objc func mPinProject(_ i: NSMenuItem) {
        guard let id = i.representedObject as? String, let p = ProjectStore.shared.project(id: id) else { return }
        setPinned(id, !p.pinned)
    }

    func setPinned(_ id: String, _ on: Bool) {
        let step = UndoStep<Bool>()
        register(T("main.project.pin.undo_name"), step) { c, s in c.setPinned(id, s.value ?? !on) }
        writes.run { [weak self] in
            guard let self = self else { return }
            guard let p = ProjectStore.shared.project(id: id), p.pinned != on else { return self.drop(step) }
            step.value = p.pinned
            do { try await ProjectStore.shared.update(id, ["pinned": on]) }
            catch {
                self.drop(step)
                self.alert(T("main.project.save_failed"), Self.projectFailure(error))
            }
        }
    }

    @objc func mRenameProject(_ i: NSMenuItem) {
        guard let p = i.representedObject as? String else { return }
        sidebar.select(.project(p))
        window?.makeFirstResponder(sidebar.outline)
        DispatchQueue.main.async { [weak self] in self?.sidebar.renameSelected() }   // after the context menu closed
    }

    /// The current project — where new captures go — set by the user (nil = none: Unassigned).
    func useProject(_ id: String?) {
        // a project whose folder is gone asks where it is first (MissingFolder.use)
        MissingFolder.use(id, via: "main_window")
    }

    // MARK: handing off (K6: to your own agent)

    /// Why these items can't be handed off — a file that doesn't parse, or everything selected discarded; nil = they
    /// can go. The menus show it as the item's tooltip, ⌘Return as a toast.
    func handOffBlocker(_ items: [ItemRow]) -> String? {
        let check = items.filter { !$0.legacy }
        if check.contains(where: \.unreadable) { return T("main.unreadable.fix_first") }
        if !check.isEmpty, check.allSatisfy(\.discarded) { return T("main.dispatch.discarded") }
        return nil
    }

    /// Copy instruction / full text for your own agent app (K6). The sheet is written and the items marked handed off
    /// when you copy — that click is the hand-off.
    ///
    /// It runs with the window's other writes (after an A or D pressed just before it), one at a time — a second ⌘↩
    /// while one is being written is ignored, never a second note — and it is a step of its own on the undo stack: ⌘Z
    /// puts the items back where they were (not past the hand-off to an older step), and leaves alone any item the
    /// agent has reported on since.
    func handOff(uids: [String], what: String, reply: @escaping ([String: Any]?) -> Void) {
        let items = model.items(uids: uids).filter { !$0.discarded && !$0.readOnly }
        guard !items.isEmpty, !handingOff else { NSSound.beep(); return reply(nil) }
        handingOff = true
        let step = UndoStep<[(String, String)]>()
        register(StateMenu.title("hand_off"), step) { c, s in
            let redo = UndoStep<Void>()
            c.register(StateMenu.title("hand_off"), redo) { c, _ in c.handOff(uids: uids, what: what) { _ in } }
            c.undoStates(s, redo: redo)
        }
        writes.run { [weak self] in
            guard let self = self else { return }
            defer { self.handingOff = false }
            let now = self.model.items(uids: items.map(\.uid)).filter { !$0.discarded && !$0.readOnly }
            // what handoff.py --mark moves: new, to do (and handed off again, which stays as it is)
            let moving = now.filter { ["new", "todo"].contains($0.state) }
            switch await Scripts.awaiting({ Scripts.handoff(now.map(\.uid), done: $0) }) {
            case .success(let o):
                step.value = moving.map { ($0.uid, $0.state) }
                step.after = Dictionary(moving.map { ($0.uid, "handed_off") }, uniquingKeysWith: { a, _ in a })
                if moving.isEmpty { self.drop(step) }
                let text = (what == "full" ? o["full"] : o["instruction"]) as? String ?? ""
                let pb = DictationInsert.pasteboard        // a test build's own, never the user's clipboard
                pb.clearContents()
                pb.setString(text, forType: .string)
                appDelegate?.toast(T(what == "full" ? "main.handoff.copied_full" : "main.handoff.copied"), icon: .check)
                self.wrote(now)
                reply(["id": o["id"] ?? "", "path": o["path"] ?? "", "text": text])
            case .failure(let f):
                self.drop(step)
                self.alert(T("main.handoff.failed"), f.localized)
                reply(nil)
            }
        }
    }
    /// A hand-off being written (⌘↩ pressed twice: one note).
    private var handingOff = false

    @objc func mCopyInstruction() { handOffSelection(what: "instruction") }
    @objc func mCopyFull() { handOffSelection(what: "full") }
    @objc func mExportBundle() { exportBundle(uids: list.selectedItems.map(\.uid)) }
    /// The app's own sentence for a script's error code ("main.error.<code>"), nil when it has none.
    static func errorSentence(_ code: String) -> String? {
        let k = "main.error.\(code)"
        return T(k) == k ? nil : T(k)
    }

    /// Export Hand-off Bundle…: the selected items as one .zip for someone else (a summary, every item, its
    /// screenshots and clips; relative paths, so it opens on their machine) — export_local.py bundle. The Save panel
    /// is a sheet on this window, with the skill's name for it; nothing changes state. While it packs (uv, copying the
    /// clips: seconds) the island says so and the action is off; then "Saved" with Show in Finder takes that line's
    /// place, or an alert says why not (the script's own reason under ours). `to` (tests): skip the panel.
    func exportBundle(uids: [String], to fixed: URL? = nil, done: ((URL?) -> Void)? = nil) {
        let items = model.items(uids: uids).filter { !$0.readOnly }
        guard !items.isEmpty, Scripts.canWrite, !bundling else { NSSound.beep(); done?(nil); return }
        let one = Set(items.map(\.projectID)).count == 1
        let name = HandoffBundle.fileName(project: one ? items[0].projectName : nil, count: items.count, chinese: Loc.isChinese)
        let write: (URL) -> Void = { [weak self] url in
            emit(["event": "bundle_export", "items": items.count, "path": url.path])
            self?.bundling = true
            let packing = T("main.bundle.packing", TP("main.items.count", items.count))
            if let island = AppEnvironment.island {
                island.toast(packing, key: "bundle", icon: nil, seconds: 300, actionTitle: nil, action: nil)
            } else {
                self?.window?.subtitle = packing
            }
            Scripts.call("export_local.py", ["bundle", "--items"] + items.map(\.uid) + ["-o", url.path, "--lang", Loc.isChinese ? "zh" : "en"],
                         timeout: 300) { r in
                self?.bundling = false
                if AppEnvironment.island == nil { self?.updateTitle() }
                switch r {
                case .success(let o):
                    let path = URL(fileURLWithPath: o["path"] as? String ?? url.path)
                    emit(["event": "bundle_exported", "path": path.path, "items": o["items"] ?? 0, "missing": o["missing"] ?? []])
                    let text = T("main.bundle.saved", path.lastPathComponent)
                    if let island = AppEnvironment.island {
                        island.toast(text, key: "bundle", icon: .check, seconds: 8, actionTitle: T("action.reveal_in_finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([path])
                        }
                    } else {
                        appDelegate?.toast(text, icon: .check)
                    }
                    done?(path)
                case .failure(let f):
                    emit(["event": "bundle_failed", "code": f.code, "error": f.message])
                    AppEnvironment.island?.dropToasts(key: "bundle")
                    NSLog("blurt bundle: %@: %@", f.code, f.message)
                    // which folder couldn't be written, by name
                    let ours = f.code == "io" ? T("main.bundle.error.io", url.deletingLastPathComponent().lastPathComponent)
                        : Loc.has("main.bundle.error.\(f.code)", table: "Main") ? T("main.bundle.error.\(f.code)") : Self.errorSentence(f.code)
                    self?.alert(T("main.bundle.failed"), HandoffBundle.failureText(ours: ours, fallback: f.localized))
                    done?(nil)
                }
            }
        }
        if let u = fixed { return write(u) }
        let p = NSSavePanel()
        p.nameFieldStringValue = name
        p.allowedContentTypes = [.zip]
        p.canCreateDirectories = true
        p.isExtensionHidden = false
        p.message = T("main.bundle.message")
        p.prompt = T("main.bundle.save")
        guard let w = window else { if p.runModal() == .OK, let u = p.url { write(u) }; return }
        p.beginSheetModal(for: w) { r in
            if r == .OK, let u = p.url { write(u) } else { done?(nil) }
        }
        bundlePanel = p
    }
    /// AI fill-in (v0.7): items filed from notes without an agent get kind, steps, code refs — one agent run for all.
    @objc func mEnrich() {
        let items = list.selectedItems
        (NSApp.delegate as? App)?.enrich(items.map(\.uid), project: items.first.map(\.projectID).flatMap { $0 == "inbox" ? nil : $0 })
    }

    // MARK: context menus

    func contextMenu(for rows: IndexSet) -> NSMenu? {
        let items = list.selectedItems
        guard !items.isEmpty else { return nil }
        let m = NSMenu()
        m.autoenablesItems = true
        // the primary verb first (the detail's one primary button, ⌘↩)
        handOffActions(into: m, items: items)
        // what you can do from the items' state (K3), one line a row: no header and no hints (the rings say what each
        // leads to; the hint is the tooltip, and the ring's own menu, S, shows it in full). Discard waits for the end.
        let states = Scripts.canWrite ? StateMenu.actions(for: items, canHandOff: false) : []
        func state(_ a: String) -> NSMenuItem { StateMenu.item(a, items: items, selector: #selector(mState(_:)), target: self, hints: false) }
        let lead = states.filter { $0 != "discard" }
        if !lead.isEmpty {
            m.addItem(.separator())
            lead.forEach { m.addItem(state($0)) }
        }
        m.addItem(.separator())
        itemActions(into: m, items: items)
        // the one destructive verb last, on its own (as in StateMenu.menu and the Item menu)
        if states.contains("discard") {
            m.addItem(.separator())
            m.addItem(state("discard"))
        }
        return m
    }

    /// The first group of the context menu and the menu bar's Item menu: Copy Instruction for Agent (copies the
    /// instruction). `items` nil: the menu bar.
    func handOffActions(into m: NSMenu, items: [ItemRow]?) {
        let n = items?.count ?? 1
        let hand = add(m, n > 1 ? TP("main.menu.start_session_n", n) : T("main.menu.start_session"), #selector(mHandOff), key: "\r")
        hand.image = Look.target("handed_off")      // the state it leads to, as the ring's menu draws it
    }

    /// The item actions between the state rows and Discard — one builder for the context menu and the menu bar's Item
    /// menu, so both have the same entries in the same order with the same titles, symbols and keys (the menu bar's are
    /// all there and enabled per selection; the context menu leaves out what doesn't apply). `items` nil: the menu bar.
    /// Three groups: change the item, take it out of Blurt (every copy in one Copy submenu), look at its files. One
    /// symbol per action (system.md §2.7): `folder` only for projects, `sparkles` only for Organise.
    /// `inSelection`: the selection summary's ⋯ menu, which has its own Move to Project… button.
    func itemActions(into m: NSMenu, items: [ItemRow]?, inSelection: Bool = false) {
        let one = items.map { $0.count == 1 } ?? true
        let bar = items == nil
        if !inSelection { m.addItem(submenu(T("main.menu.move_to"), "folder", moveMenu())) }
        m.addItem(submenu(T("main.menu.kind"), "tag", kindMenu(items ?? [])))
        if bar || one { _ = add(m, T("main.menu.rename"), #selector(mRename), "pencil", key: "e", mods: []) }
        _ = add(m, T("main.menu.enrich"), #selector(mEnrich), "text.badge.plus")
        m.addItem(.separator())
        m.addItem(submenu(T("menu.copy"), "doc.on.doc", copyMenu()))
        _ = add(m, T("main.menu.export_bundle"), #selector(mExportBundle), "archivebox")
        m.addItem(.separator())
        _ = add(m, T("main.menu.quick_look"), #selector(mQuickLook), "eye", key: "y")
        _ = add(m, T("action.reveal_in_finder"), #selector(mReveal), "arrow.up.forward.app", key: "r", mods: [.command, .shift])
        if one, let e = Editor.preferred { _ = add(m, T("main.menu.open_in", e.name), #selector(mOpenInEditor), "chevron.left.forwardslash.chevron.right") }
        if bar || (one && items?.first?.sessionURL != nil) {
            _ = add(m, T("main.menu.review_batch"), #selector(mReviewBatch), "rectangle.stack")
        }
    }

    /// Copy ▸: the item's whole hand-off note (⇧⌘C), its link and its file's path (⌥⌘C). The instruction for your
    /// own agent is Copy Instruction for Agent (⌘↩), one row above — one command, not a second name for it here.
    /// Words only — the parent row carries the copy glyph.
    func copyMenu() -> NSMenu {
        let m = NSMenu()
        _ = add(m, T("main.cmd.copy_full"), #selector(mCopyFull), key: "c", mods: [.command, .shift])
        _ = add(m, T("main.menu.copy_link"), #selector(mCopyLink))
        _ = add(m, T("action.copy_path"), #selector(mCopyPath), key: "c", mods: [.command, .option])
        return m
    }

    @discardableResult
    func add(_ m: NSMenu, _ t: String, _ sel: Selector, _ sym: String? = nil, obj: Any? = nil, key: String = "",
             mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: sel, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = self
        i.representedObject = obj
        if let s = sym { i.image = Look.symbol(s, t) }
        m.addItem(i)
        return i
    }

    func submenu(_ t: String, _ sym: String, _ sub: NSMenu) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: nil, keyEquivalent: "")
        i.image = Look.symbol(sym, t)
        i.submenu = sub
        return i
    }

    /// Projects (most recent first) and Unassigned — the selection's current one checked.
    /// The Move to Project menu at the selected row (the way out of "Move these items to a project first").
    func showMoveMenu() {
        let t = list.table
        let r = t.selectedRow >= 0 ? t.rect(ofRow: t.selectedRow) : t.visibleRect
        window?.makeKeyAndOrderFront(nil)
        moveMenu().popUp(positioning: nil, at: NSPoint(x: r.minX + 40, y: r.maxY), in: t)
    }

    /// M (and Move to Project… in the palette): a small popover at the selection — type to filter, ↩ moves every
    /// selected item there (one ⌘Z for all of them). Nothing selected, or items that can't move: a beep.
    func pickProject() { pickProject(from: nil) }

    /// `anchor`: hang the popover from that view (the selection summary's button) instead of the selected rows.
    func pickProject(from anchor: NSView?) {
        let items = list.selectedItems.filter { !$0.readOnly }
        guard !items.isEmpty, Scripts.canWrite else { NSSound.beep(); return }
        let here = Set(items.map(\.projectID))
        let uids = items.map(\.uid)
        // what moves, in the field: "Move BA-1 to…", "Move 3 items to…"
        let subject = items.count == 1 && !items[0].itemID.isEmpty ? T("main.move.placeholder.one", items[0].itemID)
            : TP("main.move.placeholder.many", items.count)
        let p = ProjectPopover(checked: here.count == 1 ? here.first : nil, subject: subject,
                               choose: { [weak self] pid in self?.move(uids: uids, to: pid) },
                               openFolder: { [weak self] in self?.pickFolder { self?.move(uids: uids, to: $0.id) } })
        movePopover = p
        if let v = anchor {         // the selection summary's Move to Project… button: the popover hangs from it
            p.show(relativeTo: v.bounds, of: v)
            return
        }
        let t = list.table
        let rows = t.selectedRowIndexes
        let visible = rows.filter { t.rows(in: t.visibleRect).contains($0) }
        let anchor = visible.last ?? rows.first ?? 0       // under the selection, not over part of it
        if visible.isEmpty { t.scrollRowToVisible(anchor) }
        var r = t.rect(ofRow: anchor)
        if let col = t.tableColumns.firstIndex(where: { $0.identifier.rawValue == "title" }) {
            // the arrow points at the start of the title: the popover hangs from the item it moves
            r = r.intersection(t.rect(ofColumn: col))
            r.size.width = min(r.width, 24)
        }
        p.show(relativeTo: r, of: t)
    }
    /// the Move popover on show (wp6 tests read it)
    private(set) weak var movePopover: ProjectPopover?

    func moveMenu() -> NSMenu {
        let m = NSMenu()
        let here = Set(list.selectedItems.map(\.projectID))
        for p in ProjectStore.shared.projects {         // the one order: pinned, then the most recently used
            let i = add(m, ProjectLook.menuTitle(p.name), #selector(mMove(_:)), "folder", obj: p.id)
            i.toolTip = ProjectLook.menuTip(p)
            i.state = here == [p.id] ? .on : .off
        }
        if !ProjectStore.shared.projects.isEmpty { m.addItem(.separator()) }
        let u = add(m, T("project.inbox"), #selector(mMove(_:)), "tray.2", obj: "inbox")
        u.state = here == ["inbox"] ? .on : .off
        m.addItem(.separator())
        _ = add(m, T("project.open_folder"), #selector(openFolder), "folder.badge.plus")
        return m
    }

    func kindMenu(_ items: [ItemRow]) -> NSMenu {
        let m = NSMenu()
        for (k, key) in KindStyle.builtIn.enumerated() {
            let i = add(m, Look.kindName(key), #selector(mSetKind(_:)), nil, obj: key, key: "\(k + 1)", mods: [])
            i.image = Look.kindImage(key, size: KindStyle.smallSize)
            i.state = items.allSatisfy { $0.kind == key } ? .on : .off
        }
        return m
    }

    func sidebarMenu(_ s: Scope) -> NSMenu? {
        guard case .project(let id) = s, let p = model.project(id: id) else { return nil }
        let m = NSMenu()
        if !p.registered {
            _ = add(m, T("main.project.open_as"), #selector(mOpenUnregistered(_:)), "folder.badge.plus", obj: p.path)
            return m
        }
        if !FileManager.default.fileExists(atPath: p.path.path) {
            _ = add(m, T("main.missing.locate"), #selector(mLocate(_:)), "questionmark.folder", obj: id)
            m.addItem(.separator())
        }
        let cur = ProjectStore.shared.currentID == id
        let use = add(m, cur ? T("main.project.use_none") : T("main.project.use"), #selector(mUseProject(_:)), "scope", obj: cur ? nil : id)
        use.toolTip = T("main.project.use.tip")
        // the projects' one order is pinned, then the most recently used: pinning is how one stays on top
        _ = add(m, p.pinned ? T("main.project.unpin") : T("main.project.pin"), #selector(mPinProject(_:)), p.pinned ? "pin.slash" : "pin", obj: id)
        _ = add(m, T("main.project.rename"), #selector(mRenameProject(_:)), "pencil", obj: id)
        _ = add(m, T("main.project.settings"), #selector(mProjectSettings(_:)), "slider.horizontal.3", obj: id)
        m.addItem(.separator())
        _ = add(m, T("action.reveal_in_finder"), #selector(mRevealURL(_:)), "arrow.up.forward.app", obj: p.path)
        if let e = Editor.preferred { _ = add(m, T("main.menu.open_in", e.name), #selector(mOpenURLInEditor(_:)), "chevron.left.forwardslash.chevron.right", obj: p.path) }
        _ = add(m, T("action.copy_path"), #selector(mCopyURL(_:)), "doc.on.doc", obj: p.path)
        m.addItem(.separator())
        _ = add(m, T("main.project.remove"), #selector(mRemoveProject(_:)), "minus.circle", obj: id)
        return m
    }

    @objc func mHandOff() { handOffSelection() }
    @objc func mMove(_ i: NSMenuItem) { (i.representedObject as? String).map { move(uids: list.selectedItems.map(\.uid), to: $0) } }
    @objc func mSetKind(_ i: NSMenuItem) { (i.representedObject as? String).map(setKind) }
    @objc func mRename() { renameSelection() }
    @objc func mReviewBatch() {
        guard let s = list.selectedItems.first?.sessionURL else { return }
        shownJob = nil
        detail.show(session: s)
    }
    @objc func mQuickLook() { list.toggleQuickLook() }
    @objc func mCopyPath() { copyPaths() }
    @objc func mCopyLink() {
        let links = list.selectedItems.map { "blurt://item/\($0.uid)" }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(links.joined(separator: "\n"), forType: .string)
    }
    @objc func mReveal() {
        let urls = list.selectedItems.map { it -> URL in
            if let f = it.primaryFrame, FileManager.default.fileExists(atPath: f) { return URL(fileURLWithPath: f) }
            return it.fileURL
        }
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }
    @objc func mOpenInEditor() { list.selectedItems.first.map { Editor.open(file: $0.fileURL, line: nil) } }
    @objc func mRevealURL(_ i: NSMenuItem) { (i.representedObject as? URL).map { NSWorkspace.shared.activateFileViewerSelecting([$0]) } }
    @objc func mCopyURL(_ i: NSMenuItem) {
        guard let u = i.representedObject as? URL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(u.path, forType: .string)
    }
    @objc func mOpenURLInEditor(_ i: NSMenuItem) { (i.representedObject as? URL).map { Editor.open(folder: $0) } }
    @objc func mOpenUnregistered(_ i: NSMenuItem) { (i.representedObject as? URL).map { openFolders([$0]) } }
    @objc func mUseProject(_ i: NSMenuItem) { useProject(i.representedObject as? String) }
    @objc func mProjectSettings(_ i: NSMenuItem) { (i.representedObject as? String).map(projectSettings) }
    @objc func mLocate(_ i: NSMenuItem) { (i.representedObject as? String).map(locateFolder) }
    @objc func mRemoveProject(_ i: NSMenuItem) { (i.representedObject as? String).map(removeProject) }

    /// This item is being validated because its own unmodified key was pressed (key-equivalent matching), not because
    /// a menu opened.
    func isKeyMatch(_ item: NSMenuItem) -> Bool {
        guard item.keyEquivalentModifierMask.isEmpty, !item.keyEquivalent.isEmpty, let e = NSApp.currentEvent, e.type == .keyDown,
              e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        if item.keyEquivalent == "\u{8}" { return e.keyCode == 51 || e.keyCode == 117 }
        return e.charactersIgnoringModifiers?.lowercased() == item.keyEquivalent
    }

    /// The item sits in the menu bar (at any depth), not in a context or toolbar menu.
    func inMenuBar(_ item: NSMenuItem) -> Bool {
        var m = item.menu
        while let s = m?.supermenu { m = s }
        return m != nil && m === NSApp.mainMenu
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let items = list.selectedItems
        if inMenuBar(item), isKeyMatch(item) {
            return false        // a menu-bar item's single key: the list's keyDown handles it there (MainMenu.displayKey)
        }
        switch item.action {
        case #selector(mHandOff):
            // disabled with the reason as its tooltip, never an alert after the click (micro 23)
            let why = handOffBlocker(items)
            item.toolTip = why
            return Scripts.canWrite && why == nil && items.contains { !$0.discarded && !$0.readOnly }
        case #selector(mCopyInstruction), #selector(mCopyFull):
            let why = handOffBlocker(items)
            item.toolTip = why
            return Scripts.canWrite && why == nil && items.contains { !$0.discarded && !$0.readOnly }
        case #selector(mExportBundle):
            return Scripts.canWrite && !bundling && items.contains { !$0.readOnly }
        case #selector(mState(_:)):
            guard Scripts.canWrite, let a = item.representedObject as? String else { return false }
            if a == "back" {
                // the menu bar's one "back" entry says what R does for the selection
                let back = items.filter { !$0.readOnly }.compactMap { Lifecycle.backAction($0.state) }
                item.title = StateMenu.title(Set(back).count == 1 ? back[0] : "send_back")
                return !back.isEmpty
            }
            return !StateMenu.valid(a, items).isEmpty
        case #selector(mStateMenu):
            return Scripts.canWrite && !StateMenu.actions(for: items, canHandOff: true).isEmpty
        case #selector(mMove(_:)):
            guard let p = item.representedObject as? String else { return false }
            return Scripts.canWrite && items.contains { $0.projectID != p && !$0.readOnly }
        case #selector(mRename):
            // one title at a time: with several rows selected Rename is off and E beeps
            return Scripts.canWrite && items.count == 1 && !items[0].readOnly
        case #selector(mSetKind(_:)):
            if inMenuBar(item), let k = item.representedObject as? String { item.state = !items.isEmpty && items.allSatisfy { $0.kind == k } ? .on : .off }
            return Scripts.canWrite && items.contains { !$0.readOnly }
        case #selector(mRenameShownProject), #selector(mShownProjectSettings), #selector(mRevealShownProject):
            return shownProject != nil
        case #selector(mUseShownProject):
            item.title = shownProject != nil && ProjectStore.shared.currentID == shownProject ? T("main.project.use_none") : T("main.project.use")
            return shownProject != nil
        case #selector(mRemoveShownProject):
            return shownProject != nil
        case #selector(goBack): return visits.canGoBack(where: canVisit)
        case #selector(goForward): return visits.canGoForward(where: canVisit)
        case #selector(mSort(_:)):
            item.state = item.representedObject as? String == model.sort ? .on : .off
            return !model.scope.isPage
        case #selector(mSortDirection(_:)):
            item.state = item.representedObject as? Bool == model.ascending ? .on : .off
            return !model.scope.isPage
        case #selector(mClearFilters):
            return model.filtered
        case #selector(mEnrich):
            return Scripts.canWrite && items.contains { !$0.readOnly && !$0.discarded }
        case #selector(mReviewBatch):
            return items.count == 1 && items[0].sessionURL != nil
        case #selector(mReveal), #selector(mCopyPath), #selector(mCopyLink), #selector(mQuickLook), #selector(mOpenInEditor):
            return !items.isEmpty
        default: return true
        }
    }

    // MARK: WebHostActions

    func reveal(file: URL) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    /// The detail page's eye on one picture: the item's other pictures come along (←/→), starting at that one.
    func quickLook(files: [URL]) {
        let all = detail.currentItem.map(ItemListController.frameURLs) ?? []
        if files.count == 1, let i = all.firstIndex(where: { $0.standardizedFileURL == files[0].standardizedFileURL }) {
            list.toggleQuickLook(all, start: i)
        } else {
            list.toggleQuickLook(files)
        }
    }
    func webWrote() { detail.currentItem.map { Scripts.indexUpdate([$0.fileURL]) } }
    /// ⌘Z took back a step the detail page made on another item than the one selected: show that one, like the
    /// list's own undo does.
    func webUndid(_ uid: String) {
        guard detail.currentItem?.uid != uid, !uid.isEmpty else { return }
        if model.row(of: uid) != nil { list.select(id: uid) }
    }
    func revealJob(_ id: String) { reveal(job: id) }

    func openCode(_ ref: String, item: ItemRow?) {
        let repo = item.flatMap { ProjectStore.shared.project(id: $0.projectID) }.map(\.path)
        Editor.open(ref: ref, repo: repo, session: item?.sessionURL)
    }

    func jobAction(_ action: String, job: Job) {
        switch action {
        case "log": NSWorkspace.shared.open(JobFiles.log(job.id))
        case "retry":
            // the detail follows the new run (or the one already at it), never the failed one's Try Again
            var new: String?
            if let s = job.session { new = AppEnvironment.process?(s, job.captures.isEmpty ? nil : job.captures, job.project == "inbox" ? nil : job.project) ?? nil }
            else if !job.items.isEmpty { new = (NSApp.delegate as? App)?.enrich(job.items, project: job.project == "inbox" ? nil : job.project) }   // AI fill-in
            if let n = new {
                JobStore.shared.rescan()
                selectJob(n)
            }
        case "dismiss":
            // a failure put away: it leaves the jobs section; the recording keeps its files
            JobFiles.rewrite(job.id) { $0["dismissed"] = true }
            JobStore.shared.rescan()
            if shownJob == job.id { shownJob = nil; list.jobs.selected = nil; list.recordings.selected = nil; listSelectionChanged() }
        case "items":
            if let first = job.items.first { reveal(uid: first) }
        case let a where a.hasPrefix("item:"):          // an item the job wrote, from its detail
            reveal(uid: String(a.dropFirst(5)))
        case "stop":                                     // an organising run: Stop in its detail (⌘.)
            JobStop.stop(job)
        case "agents":                                   // a signed-out agent: Settings → Agents, where it signs in
            AppEnvironment.settings?.show(pane: "agents")
        default: break
        }
    }

    // MARK: toolbar actions

    @objc func record() { appDelegate?.startRecording(useLast: false) }
    @objc func snap() { snapper.hotkey() }
    @objc func showPalette() { palette.toggle() }

    // MARK: keys that work wherever the focus is

    func handleKeyEquivalent(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if mods == .command {
            switch ch {
            case "k": palette.toggle(); return true
            case "f": focusSearch(); return true
            case "0": go(.home); return true
            case "[": goBack(); return true
            case "]": goForward(); return true
            default: break
            }
            // the items' places and the projects exist with Recording on (Capabilities.swift)
            if Capability.recording.isOn {
                switch ch {
                case "o": openFolder(); return true
                case "1": go(.inbox); return true
                case "2": go(.inProgress); return true
                case "3": go(.unassigned); return true
                case "4": go(.all); return true
                default: break
                }
            }
            if Capability.recording.isOn, let n = Int(ch), n >= 5, n <= 9 {
                let ps = shortcutProjects
                if n - 5 < ps.count { go(.project(ps[n - 5].id)) } else { NSSound.beep() }
                return true
            }
            if e.keyCode == 36 || e.keyCode == 76, window?.firstResponder === list.table { handOffSelection(); return true }
        }
        if mods == [.command, .shift], ch == "r" { mReveal(); return true }
        if mods == [.command, .shift], ch == "c", window?.firstResponder === list.table { mCopyFull(); return true }
        if mods == [.command, .option], ch == "c" { copyPaths(); return true }
        return false
    }

    // MARK: toolbar

    static let recordID = NSToolbarItem.Identifier("record"), snapID = NSToolbarItem.Identifier("snap")
    static let backID = NSToolbarItem.Identifier("back"), forwardID = NSToolbarItem.Identifier("forward")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.toolbarItems(for: .inbox) }

    /// The items' toolbar: Record and Snap (the capture pair, the window's own actions); the place's name, its order,
    /// Filter and search are the list's (ListHeading), so they sit on the list, not over the detail. Moving and handing
    /// off act on the selection, so they live with it (the detail, the Item and context menus, M / ⌘↩, ⌘K) — not twice
    /// on screen. A page (Dictation, Home, Cards, Settings…) names itself in its own heading and has its actions on the
    /// page: only the sidebar button and Back / Forward. Record and Snap show while their capabilities are on. No page has a title item.
    static func toolbarItems(for scope: Scope) -> [NSToolbarItem.Identifier] {
        if scope.isPage { return [.toggleSidebar, .sidebarTrackingSeparator, backID, forwardID] }
        return [.toggleSidebar, .sidebarTrackingSeparator, backID, forwardID, .flexibleSpace]
            + (Capability.recording.isOn ? [recordID] : []) + (Capability.cards.isOn ? [snapID] : [])
    }

    /// Swap the toolbar's items for the page's (the sidebar button stays as it is).
    func syncToolbar(for scope: Scope) {
        guard let tb = window?.toolbar else { return }
        let want = Self.toolbarItems(for: scope)
        for (n, it) in tb.items.enumerated().reversed() where !want.contains(it.itemIdentifier) { tb.removeItem(at: n) }
        for (n, id) in want.enumerated() where n >= tb.items.count || tb.items[n].itemIdentifier != id {
            tb.insertItem(withItemIdentifier: id, at: n)
        }
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        func button(_ label: String, _ sym: String, _ sel: Selector, tip: String) -> NSToolbarItem {
            let i = NSToolbarItem(itemIdentifier: id)
            i.label = label
            i.paletteLabel = label
            i.toolTip = tip
            i.image = Look.symbol(sym, label, size: 15)
            i.target = self
            i.action = sel
            i.isBordered = true
            return i
        }
        switch id {
        case Self.backID, Self.forwardID:
            let back = id == Self.backID
            let i = button(T(back ? "menu.back" : "menu.forward"), back ? "chevron.left" : "chevron.right", back ? #selector(goBack) : #selector(goForward),
                           tip: T(back ? "menu.back" : "menu.forward") + (back ? " ⌘[" : " ⌘]"))
            i.isNavigational = true
            return i
        case Self.recordID:
            return button(T("main.action.record"), "record.circle", #selector(record), tip: T("main.toolbar.record.tip", hk(.toggleRecord)))
        case Self.snapID:
            return button(T("main.action.snap"), "camera.viewfinder", #selector(snap), tip: T("main.toolbar.snap.tip", hk(.snap)))
        default: return nil
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case Self.backID: return visits.canGoBack(where: canVisit)
        case Self.forwardID: return visits.canGoForward(where: canVisit)
        default: return true
        }
    }

    /// A menu of the list's heading, under the button that opens it (left edges aligned, as a pull-down's).
    func popUp(_ menu: NSMenu?, under v: NSView) {
        guard let m = menu else { return }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: v.isFlipped ? v.bounds.maxY + 4 : -4), in: v)
    }

    // MARK: the order (the heading's sort button, View ▸ Sort By)

    /// The sort keys, the current one checked, then the direction: one menu on the heading's button and in View ▸ Sort By.
    func sortMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        m.addItem(menuHeader(T("menu.sort_by")))
        for (key, title) in Self.sortKeys {
            add(m, title, #selector(mSort(_:)), obj: key).state = model.sort == key ? .on : .off
        }
        m.addItem(.separator())
        add(m, T("main.sort.ascending"), #selector(mSortDirection(_:)), obj: true).state = model.ascending ? .on : .off
        add(m, T("main.sort.descending"), #selector(mSortDirection(_:)), obj: false).state = model.ascending ? .off : .on
        return m
    }

    // MARK: the filter (the heading's Filter button, View ▸ Filter, the filter line above the list)

    /// Kinds (any number; none = all, each with its count here) and, where the place has one, the State filter; then
    /// Clear Filters. The same menu everywhere it opens.
    func filterMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        m.addItem(menuHeader(T("main.filter.kind_header")))
        let all = add(m, T("main.filter.all_kinds"), #selector(mFilterKind(_:)), obj: "")
        all.state = model.kinds.isEmpty ? .on : .off
        let counts = model.kindCounts()
        for k in KindStyle.builtIn {
            let i = add(m, Look.kindPlural(k), #selector(mFilterKind(_:)), obj: k)
            i.image = Look.kindImage(k, size: KindStyle.smallSize)
            i.state = model.kinds.contains(k) ? .on : .off
            if let n = counts[k] {
                if #available(macOS 14.0, *) { i.badge = NSMenuItemBadge(string: Loc.number(n)) }
                else { i.title += "  \(Loc.number(n))" }
            }
        }
        if PlaceFilters.showsState(model.scope.key) {
            m.addItem(.separator())
            m.addItem(menuHeader(T("main.filter.state_header")))
            func st(_ title: String, _ value: String?, ring: String?, symbol: String? = nil) {
                let i = add(m, title, #selector(mFilterState(_:)), obj: value ?? "")
                i.image = ring.map { Look.ring($0, size: 14) } ?? symbol.flatMap { Look.symbol($0, "", size: 12) }
                i.state = model.state == value ? .on : .off
            }
            st(T("main.filter.live"), nil, ring: nil)
            // "needs you" is a place (the Inbox), not a state: an old saved filter that says it still works
            if model.state == "inbox" { st(T("main.filter.needs_you"), "inbox", ring: nil, symbol: "tray") }
            for s in Lifecycle.live { st(Look.stateName(s), s, ring: s) }
            st(Look.stateName("discarded"), "discarded", ring: "discarded")
        }
        m.addItem(.separator())
        let clear = add(m, T("main.empty.clear_filters"), #selector(mClearKindAndState))
        clear.isEnabled = !model.kinds.isEmpty || model.shownState != nil
        return m
    }

    /// The Filter menu under the heading's Filter button, as a click on it opens it (tests and View ▸ Filter…).
    @objc func showFilterMenu() {
        let f = list.heading.filter
        if f.window != nil, !f.isHiddenOrHasHiddenAncestor { return popUp(filterMenu(), under: f) }
        let v = list.view
        filterMenu().popUp(positioning: nil, at: NSPoint(x: 16, y: v.isFlipped ? 8 : v.bounds.maxY - 8), in: v)
    }

    /// The sort menu under the heading's sort button (tests).
    func showSortMenu() { popUp(sortMenu(), under: list.heading.sort) }

    @objc func mFilterKind(_ i: NSMenuItem) {
        guard let k = i.representedObject as? String else { return }
        if k.isEmpty { model.kinds = [] } else if model.kinds.contains(k) { model.kinds.remove(k) } else { model.kinds.insert(k) }
        list.filtersChanged()
    }
    @objc func mFilterState(_ i: NSMenuItem) {
        guard let v = i.representedObject as? String else { return }
        model.state = v.isEmpty ? nil : v
        list.filtersChanged()
    }
    @objc func mClearKindAndState() { list.clearKindAndState() }

    /// The heading's controls follow the list: the order on the sort button, the Filter button's state and count, and
    /// the search row only where there is something to search (or a search or filter is what emptied the list).
    func syncListControls() {
        let h = list.heading
        let key = Self.sortKeys.first { $0.0 == model.sort }?.1 ?? T("main.sort.updated")
        let dir = T(model.ascending ? "main.sort.ascending" : "main.sort.descending")
        h.set(sortTitle: key, ascending: model.ascending, label: T("main.sort.label", key, dir))
        let n = model.kinds.count + (model.shownState != nil ? 1 : 0)
        h.set(filters: n, tip: n > 0 ? (FilterBar.describe(model) ?? T("main.toolbar.filter.tip")) : T("main.toolbar.filter.tip"))
        let something = !model.nothingListed && !model.placeIsEmpty
        h.sort.isHidden = !something
        h.filter.isHidden = !something
        h.showSearch(something)
    }

    func controlTextDidChange(_ n: Notification) {
        guard let f = n.object as? NSSearchField else { return }
        if let p = page, f === p.search { return setDictationQuery(f.stringValue) }
        guard f === list.heading.search else { return }
        searchItems(f.stringValue)
    }

    /// The items' search, as typed: the place's rows that match, the first selected if nothing still is.
    func searchItems(_ q: String) {
        model.text = q
        model.reload()
        if list.table.selectedRow < 0, model.rowCount > 0 { list.table.selectRowIndexes([0], byExtendingSelection: false) }
        list.scrollToStart()
    }

    /// The place on show, searched for `q` alone: no kind or state left chosen (Home's search goes on in All Items).
    func findItems(_ q: String) {
        model.kinds = []; model.state = nil
        list.heading.search.stringValue = q
        searchItems(q)
    }

    /// In a list's search field: ↓ or ↩ go into the results (the first one selected if none is), Esc clears the search
    /// and goes back to the list — Mail's and Finder's list search.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        let down = sel == #selector(NSResponder.moveDown(_:)) || sel == #selector(NSResponder.insertNewline(_:))
        let esc = sel == #selector(NSResponder.cancelOperation(_:))
        guard down || esc else { return false }
        if let p = page, control === p.search {
            if esc, !control.stringValue.isEmpty { control.stringValue = ""; setDictationQuery("") }
            dictation.model.selectFirstIfNone()
            focusList()
            return true
        }
        guard control === list.heading.search else { return false }
        if esc, !control.stringValue.isEmpty { control.stringValue = ""; searchItems("") }
        window?.makeFirstResponder(list.table)
        if list.table.selectedRow < 0, model.rowCount > 0 { list.table.selectRowIndexes([0], byExtendingSelection: false) }
        if let r = list.table.selectedRowIndexes.first { list.table.scrollRowToVisible(r) }
        return true
    }

    // MARK: index watcher (FSEvents → index.py update)

    func updateWatcher() {
        let stores = ProjectStore.shared.projects.map(\.store.path) + [ProjectStore.shared.inbox.store.path]
        let legacy = [BlurtPaths.workspace.appendingPathComponent("recordings").path]
        let all = (stores + legacy).sorted()
        guard all != watchedRoots else { return }
        watchedRoots = all
        watcher?.stop()
        let w = IndexWatcher(stores: stores.map { URL(fileURLWithPath: $0) }, legacyRoots: legacy.map { URL(fileURLWithPath: $0) })
        w.onChange = { paths in Scripts.indexUpdate(paths) }
        w.start()
        watcher = w
    }

    // MARK: window state

    struct State: Codable {
        var frame: String?, sidebar: Double?, detail: Double?, sidebarCollapsed: Bool?
        var scope: String?, sort: String?, ascending: Bool?
        /// each place's kinds and State filter (PlaceFilters)
        var filters: PlaceFilters?
        /// before 0.9: one filter for the whole window (read once, for the place it was saved in)
        var kinds: [String]?, state: String?
        var selected: [String]?, open: Bool?
        /// the window has opened on Home once (v1.0.23: an install from before Home lands there the first time,
        /// then where it was left, as ever)
        var homeSeen: Bool?
        /// ⌘Q's "Blurt is still in the menu bar" was shown
    }
    static var stateURL: URL { BlurtPaths.home.appendingPathComponent("ui/main-window.json") }

    static func loadState() -> State? {
        (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
    }

    func scheduleSave() {
        guard restored else { return }
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.saveState(open: self?.window?.isVisible == true) }
    }

    func saveState(open: Bool) {
        guard restored, let w = window else { return }
        let items = split.splitViewItems
        var s = State()
        s.frame = w.frameDescriptor
        // (folded away for Settings in a narrow window: still there the next time)
        s.sidebar = sidebarFolded.map { Double($0) } ?? (items[0].isCollapsed ? nil : Double(items[0].viewController.view.frame.width))
        s.sidebarCollapsed = items[0].isCollapsed && sidebarFolded == nil
        s.detail = foldedForEmpty ? detailWidthBeforeFold
            : Double((items[2].isCollapsed && model.scope == .dictation ? page?.detailWidth : nil) ?? items[2].viewController.view.frame.width)
        // Settings isn't a place to come back to: the window opens where it was before
        let place = model.scope == .settings ? parked?.scope ?? .home : model.scope
        if case .session = place {} else { s.scope = place.key }
        s.homeSeen = true
        s.filters = model.allFilters
        s.sort = model.sort; s.ascending = model.ascending
        s.selected = model.scope == .settings ? parked?.selected ?? [] : list.selectedIDs
        s.open = open
        try? FileManager.default.createDirectory(at: Self.stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.stateURL, options: .atomic) }
    }

    func restoreState() {
        guard let w = window else { return }
        _ = list.view; _ = sidebar.view; _ = detail.view
        let s = Self.loadState()
        if let f = s?.frame { w.setFrame(from: f) } else { w.center() }
        // Home the first time (a new install, or the first launch with a Home); then where the window was left
        model.scope = s?.homeSeen == true ? s?.scope.flatMap(Scope.init(key:)) ?? .home : .home
        if case .project(let p) = model.scope, ProjectStore.shared.project(id: p) == nil { model.scope = .home }
        if let c = model.scope.capability, !c.isOn { model.scope = .home }     // its capability was turned off since
        var filters = s?.filters ?? PlaceFilters()
        if s?.filters == nil, let old = s, old.kinds?.isEmpty == false || old.state != nil {
            filters.set(PlaceFilter(kinds: old.kinds ?? [], state: old.state), for: model.scope.key)   // never a state the place can't show
        }
        model.filters = filters
        model.applyFilters()
        model.text = ""          // like Finder and Mail: a new window starts without the last search
        model.sort = s.flatMap { ["status", "work"].contains($0.sort) ? "state" : $0.sort } ?? "updated"
        model.ascending = s?.ascending ?? false
        list.heading.search.stringValue = model.text
        list.table.sortDescriptors = [NSSortDescriptor(key: model.sort, ascending: model.ascending)]
        model.reloadAll()
        sidebar.select(model.scope)
        list.reload(keep: s?.selected ?? [])
        if list.table.selectedRow < 0, model.rowCount > 0 { list.table.selectRowIndexes([0], byExtendingSelection: false) }
        listSelectionChanged()
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let sv = self.split.splitView
            if s?.sidebarCollapsed == true { self.split.splitViewItems[0].isCollapsed = true }
            else if let sb = s?.sidebar { sv.setPosition(CGFloat(sb), ofDividerAt: 0) }
            // an empty place folded the detail away (fitDetailToPlace): setting its divider would bring back a blank
            // column beside the empty state (dogfood: the first launch's empty Inbox kept one, a new project didn't)
            if self.split.splitViewItems[2].isCollapsed {
            } else if let d = s?.detail, d > 0 { sv.setPosition(sv.bounds.width - CGFloat(d) - sv.dividerThickness, ofDividerAt: 1) }
            else {
                let side = self.split.splitViewItems[0].isCollapsed ? 0 : self.sidebar.view.frame.width
                sv.setPosition(min(sv.bounds.width - 460, side + 560), ofDividerAt: 1)
            }
            self.fitDetailToPlace()
        }
    }

    func windowDidResize(_ notification: Notification) { fitSidebar(); scheduleSave() }
    func windowDidMove(_ notification: Notification) { scheduleSave() }
    func windowDidBecomeKey(_ notification: Notification) { NSApp.mainMenu = MainMenu.build() }

    func windowWillClose(_ notification: Notification) {
        saveState(open: false)
        // closed on Settings: the next time the window opens it is where it was before, as closing the settings window
        // used to leave it; Back starts over
        if model.scope == .settings {
            go(parked.flatMap { canVisit($0) ? $0.scope : nil } ?? .home)
            shownFullPage?.didHide()
        }
        page?.didHide()
        visits = PageHistory()
        palette.close()
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { QLPreviewPanel.shared().orderOut(nil) }
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        if let w = window, w.isVisible { a.beginSheetModal(for: w) } else { a.runModal() }
    }
}

/// One column of the split view whose content can be swapped — the items or the Dictation page — without touching
/// the split view itself (its divider positions and saved widths stay as they are).
/// A page once shown stays in the column, hidden, its frame frozen: taking a SwiftUI page out of the window and putting
/// it back made it rebuild its whole tree, and pinning it with constraints laid every page out again whenever the column
/// changed width (the detail folding for Home, unfolding for Dictation). Frames: the page on show follows the column
/// (autoresizing), a hidden one keeps its size, and coming back at the same size lays nothing out (2026-12-12: Home
/// 0.41 s → ~0.04 s). What a page does on show and hide is FullPage.didShow / didHide.
final class ColumnController: NSViewController {
    private(set) var current: NSViewController

    init(_ vc: NSViewController) {
        current = vc
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        view.autoresizesSubviews = true
        embed(current)
    }

    func show(_ vc: NSViewController) {
        guard vc !== current else { return }
        let old = current
        current = vc
        guard isViewLoaded else { return }
        embed(vc)
        old.view.autoresizingMask = []
        old.view.isHidden = true
    }

    private func embed(_ vc: NSViewController) {
        let v = vc.view
        if vc.parent !== self {
            vc.parent?.removeFromParent()      // (a page moves columns only in tests)
            addChild(vc)
            v.translatesAutoresizingMaskIntoConstraints = true
            view.addSubview(v)
        }
        if v.frame != view.bounds { v.frame = view.bounds }
        v.autoresizingMask = [.width, .height]
        v.isHidden = false
    }
}

