// Settings (⌘, from the menus; the sidebar's last row; blurt://settings/<page>[/<row>]): a page of the main window
// (2026-12-11, docs/design/capabilities.md §5; before, a window of its own beside this one).
//   Navigation  a column at the page's left: "Settings", the search field (⌘F focuses it, Esc clears it, ↓ / ↑ walk the
//               results, ↩ opens one), then Settings' own pages (SettingsCatalog.settingsPanes): General, Models & API,
//               Shortcuts, Recording & Projects, Agents, Privacy, Storage. White, with a neutral grey selection, so it
//               never reads as a second copy of the main sidebar's grey and green. While searching, the pages with
//               matches show how many; the others are dimmed (with no match anywhere, none are).
//   Page        the settings (SwiftUI, SettingsKit's SettingsPage), or the search results (SettingsSearch.swift). Each
//               page is kept once made, so switching back doesn't reload it.
//   Features    a feature's options are not here but on its own page, in its Options tab (FeaturePage.swift). The search
//               finds them too, says where they are and goes there.
//   Off         a capability that is turned off has no page: the navigation, the search and the Shortcuts page's rows
//               follow SettingsCatalog.paneShown / rowShown, and are rebuilt when a switch flips (SettingsFeatures). The
//               page on show going away moves to General, at that capability's switch; a link to an off capability's
//               page or row lands there too.
// SettingsController is the way in for the whole app: show(pane:) takes a link ("speech", "speech/dictation",
// "cards/snap_sound", an old one) and SettingsCatalog.destination says where it lands: here, or on a feature's page. nil
// opens the last page of Settings (app.settings_pane). State (page, query) lives in SettingsNavigator, the row to scroll
// to in SettingsFlash.
import AppKit
import Combine
import SwiftUI
import BlurtCore

enum SettingsPane: String, CaseIterable {
    // SettingsCatalog.panes: the features' (their pages' Options tab), then Settings' own
    case dictation, cards, screenText = "screentext", remote
    case general, speech, shortcuts, recording, agents, privacy, storage

    var info: SettingsPaneInfo? { SettingsCatalog.pane(rawValue) }
    /// false while the capability it is the settings of is turned off: not listed, not opened
    var shown: Bool { SettingsCatalog.paneShown(rawValue) }
    var title: String { info.flatMap { SettingsCatalog.text($0.title) } ?? rawValue }
    var symbol: String { info?.symbol ?? "gearshape" }
    /// The main window's place it is on: Settings, or the feature's page.
    var scope: Scope {
        switch self {
        case .dictation: return .dictation
        case .cards: return .cards
        case .screenText: return .screenText
        case .remote: return .phone
        default: return .settings
        }
    }

    @MainActor @ViewBuilder var page: some View {
        switch self {
        case .general: GeneralPane()
        case .cards: CardsPane()
        case .recording: RecordingPane()
        case .shortcuts: ShortcutsPane()
        case .remote: RemotePane()
        case .speech: SpeechPane()
        case .dictation: DictationPane()
        case .screenText: ScreenTextPane()
        case .agents: AgentsPane()
        case .privacy: PrivacyPane()
        case .storage: StoragePane()
        }
    }
}

extension SettingsPlace {
    /// Where it is, as the search says it: "Shortcuts", "Dictation > Options", "Dictation > History".
    @MainActor var title: String {
        guard let p = SettingsPane(rawValue: pane) else { return pane }
        guard p.scope != .settings else { return p.title }
        return T("settings.place", p.title, tab == .options ? T("feature.tab.options") : FeatureTabs.main(p))
    }
}

/// The capabilities that are off, as Settings shows them now: the navigation, the search, General's switches, the
/// Shortcuts page's rows and "new snaps go to" follow it. Whoever flipped a switch — General here, config.json by hand
/// (CapabilityWatch says so) — it is read again from the config.
@MainActor
final class SettingsFeatures: ObservableObject {
    static let shared = SettingsFeatures()
    @Published private(set) var off: Set<Capability> = Capability.off
    private var observers: [NSObjectProtocol] = []

    private init() {
        // Dictation's switch is the Dictation capability, and says so by its own notification
        for name in [Capability.didChange, Dictation.settingsChanged] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            })
        }
    }

    func look() {
        let now = Capability.off
        if now != off { off = now }
    }

    /// Turns a capability on or off, as its switch in General does. Dictation's is record.dictation.enabled, then
    /// Dictation.apply: the key is let go or listened to at once; the others are Capability.set. Whatever the config
    /// answered is what shows.
    func set(_ c: Capability, on: Bool) {
        if c == .dictation {
            Dictation.set("enabled", on ? nil : false)
            Dictation.shared.apply()
        } else {
            Capability.set(c, on: on)
        }
        emit(["event": "settings_feature", "feature": c.rawValue, "on": c.isOn])
        look()
    }
}

// MARK: - the way in

final class SettingsController: NSObject, SettingsHosting {
    static let shared = SettingsController()

    /// Opens the main window where a link to a setting lands, the row it names in view and flashed. nil: Settings, at
    /// its last page, the cursor in the search field.
    func show(pane link: String?) {
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                SettingsFeatures.shared.look()
                let w = MainWindowController.shared
                guard let to = SettingsCatalog.destination(link) else {
                    if !SettingsNavigator.shared.pane.shown { SettingsNavigator.shared.go(.general) }
                    w.show()
                    w.go(.settings)
                    page.focusSearch()
                    emit(["event": "settings", "pane": SettingsNavigator.shared.pane.rawValue])
                    Dictation.shared.nudge("settings")      // dictation can't hear its key: say so (about daily)
                    return
                }
                w.show()
                open(to)
                emit(["event": "settings", "pane": to.place.pane, "tab": to.place.tab.rawValue, "row": to.row ?? NSNull(), "link": link ?? ""])
                if to.place.pane != SettingsPane.dictation.rawValue { Dictation.shared.nudge("settings") }
            }
        }
    }

    /// The page and tab of a destination, in the main window as it is; its row asked for.
    @MainActor
    func open(_ to: SettingsDestination) {
        guard let p = SettingsPane(rawValue: to.place.pane) else { return }
        let w = MainWindowController.shared
        if p.scope == .settings {
            SettingsNavigator.shared.go(p)
            w.go(.settings)
            page.focusList()                // the row is what it came for: the keys stay with the navigation
        } else {
            w.go(p.scope)
            w.show(tab: to.place.tab, of: p)
        }
        if let r = to.row { SettingsFlash.shared.ask(SettingsFlash.Request(id: r, place: to.place)) }
    }

    @MainActor var page: SettingsScreen { MainWindowController.shared.fullPage(.settings) as! SettingsScreen }

    /// The settings on show: a page of Settings, or a feature page's Options tab; nil when the window shows neither.
    @MainActor var shownPane: SettingsPane? {
        let w = MainWindowController.shared
        guard w.window?.isVisible == true else { return nil }
        if w.model.scope == .settings { return SettingsNavigator.shared.pane }
        return SettingsPane.allCases.first { $0.scope == w.model.scope && $0.scope != .settings && w.tab(of: $0) == .options }
    }

    /// Tests (`settingsscroll top|bottom|N`): scroll the visible settings, for a screenshot of their lower part.
    @MainActor
    func scrollPane(_ to: String) -> Bool {
        let w = MainWindowController.shared
        var queue: [NSView] = [w.model.scope == .settings ? page.detail.view : w.listColumn.current.view]
        while !queue.isEmpty {
            let v = queue.removeFirst()
            if let s = v as? NSScrollView, let doc = s.documentView, !(doc is NSTableView) {
                let minY = -s.contentView.contentInsets.top
                let maxY = max(minY, doc.frame.height - s.contentView.bounds.height)
                let y = to == "bottom" ? maxY : to == "top" ? minY : min(maxY, minY + (Double(to) ?? 0))
                s.contentView.scroll(to: NSPoint(x: 0, y: doc.isFlipped ? y : maxY - y))
                s.reflectScrolledClipView(s.contentView)
                return true
            }
            queue += v.subviews
        }
        return false
    }
}

// MARK: - the page

/// Settings in the main window: its navigation and the page (or the search results) beside it.
final class SettingsScreen: FullPage {
    let nav: SettingsNavController = MainActor.assumeIsolated { SettingsNavController() }
    let detail: SettingsDetailController = MainActor.assumeIsolated { SettingsDetailController() }
    private var subs: Set<AnyCancellable> = []

    /// The navigation column's width: the longest page name whole ("Recording & Projects").
    static let navWidth: CGFloat = 208
    /// What the settings need beside it before the window's own sidebar gives way (MainWindowController.fitSidebar).
    static let pageWidth: CGFloat = 560

    lazy var viewController: NSViewController = MainActor.assumeIsolated { make() }

    @MainActor private func make() -> NSViewController {
        let root = NSViewController()
        let v = SettingsGround()
        root.view = v
        let rule = NSBox()
        rule.boxType = .separator
        for c in [nav, detail] as [NSViewController] { root.addChild(c) }
        for s in [nav.view, rule, detail.view] as [NSView] { s.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(s) }
        let top = v.safeAreaLayoutGuide.topAnchor
        NSLayoutConstraint.activate([
            nav.view.topAnchor.constraint(equalTo: top), nav.view.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            nav.view.leadingAnchor.constraint(equalTo: v.leadingAnchor), nav.view.widthAnchor.constraint(equalToConstant: Self.navWidth),
            rule.topAnchor.constraint(equalTo: top), rule.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            rule.leadingAnchor.constraint(equalTo: nav.view.trailingAnchor), rule.widthAnchor.constraint(equalToConstant: 1),
            detail.view.topAnchor.constraint(equalTo: v.topAnchor), detail.view.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            detail.view.leadingAnchor.constraint(equalTo: rule.trailingAnchor), detail.view.trailingAnchor.constraint(equalTo: v.trailingAnchor),
        ])
        follow()
        return root
    }

    @MainActor private func follow() {
        // the last page, for next time
        SettingsNavigator.shared.$pane.dropFirst().removeDuplicates().sink { p in Config.shared.set("app.settings_pane", p.rawValue) }.store(in: &subs)
        // a capability was turned on or off: its page comes or goes (the config is written by then)
        SettingsFeatures.shared.$off.dropFirst().removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated {
                SettingsNavigator.shared.capabilitiesChanged(visible: SettingsController.shared.shownPane != nil)
                self?.nav.rebuild()
                self?.detail.prune()
                emit(["event": "settings_features", "off": Capability.off.map(\.rawValue).sorted(), "pane": SettingsNavigator.shared.pane.rawValue])
            }
        }.store(in: &subs)
    }

    func didShow() { MainActor.assumeIsolated { nav.rebuild() } }
    func didHide() { MainActor.assumeIsolated { ShortcutField.active?.stop() } }

    @MainActor func focusSearch() { nav.focusSearch() }
    @MainActor func focusList() { nav.focusList() }
}

/// The page's ground, the content pages' own (white, or the dark window's), under the navigation and the settings alike.
final class SettingsGround: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = NSColor.textBackgroundColor.cgColor }
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    override func isAccessibilityElement() -> Bool { false }
}

/// The settings on show, or the search results. Pages are made once and kept (their models keep what they loaded).
final class SettingsDetailController: NSViewController {
    private var pages: [SettingsPane: NSViewController] = [:]
    private lazy var results: NSViewController = Self.host(AnyView(SettingsSearchResults()))
    private var current: NSViewController?
    private var subs: Set<AnyCancellable> = []

    private static func host(_ v: AnyView) -> NSViewController {
        let vc = NSHostingController(rootView: v)
        vc.sizingOptions = []           // the window sizes the page, not the other way round
        return vc
    }

    /// The pages that are gone (their capability was turned off) are let go: back on, the page is made again and reads
    /// its settings afresh. The one on show stays until the navigator has moved on.
    @MainActor
    func prune() { pages = pages.filter { $0.key.shown || $0.value === current } }

    override func loadView() { view = NSView(frame: NSRect(x: 0, y: 0, width: 660, height: 620)) }

    override func viewDidLoad() {
        super.viewDidLoad()
        let nav = SettingsNavigator.shared
        nav.$pane.combineLatest(nav.$query.map { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.removeDuplicates())
            .receive(on: RunLoop.main)
            .sink { [weak self] pane, searching in MainActor.assumeIsolated { self?.show(searching ? nil : pane) } }
            .store(in: &subs)
    }

    @MainActor
    private func show(_ pane: SettingsPane?) {
        let vc: NSViewController
        if let p = pane {
            if let made = pages[p] { vc = made } else { vc = Self.host(AnyView(p.page)); pages[p] = vc }
        } else { vc = results }
        guard vc !== current else { return }
        current?.view.removeFromSuperview()
        current?.removeFromParent()
        addChild(vc)
        vc.view.frame = view.bounds
        vc.view.autoresizingMask = [.width, .height]
        view.addSubview(vc.view)
        current = vc
        prune()
    }
}

// MARK: - the navigation

/// The table with the pages: ↑ / ↓ move between them, ↑ from the first goes back to the search field.
final class SettingsNavTable: NSTableView {
    var onTop: (() -> Void)?
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 126, selectedRow <= 0, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty { onTop?(); return }
        super.keyDown(with: e)
    }
}

/// Neutral grey, rounded, the same in a key window and behind another one; a shade stronger with the keyboard on it.
final class SettingsNavRowView: NSTableRowView {
    override var isEmphasized: Bool { get { false } set { needsDisplay = true } }
    override func drawSelection(in dirtyRect: NSRect) {
        let table = superview as? NSTableView
        let keys = table != nil && window?.firstResponder === table && window?.isKeyWindow == true
        NSColor.labelColor.withAlphaComponent(keys ? 0.11 : 0.07).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
}

final class SettingsNavController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let search = NSSearchField()
    let table = SettingsNavTable()
    private var panes: [SettingsPane] = []
    private var syncing = false
    private var subs: Set<AnyCancellable> = []

    /// the column's edges: the search field and the selection share one, the heading and the glyphs sit 8 pt in
    private static let edge: CGFloat = 12, inset: CGFloat = 8

    override func loadView() {
        let heading = NSTextField(labelWithString: T("settings.window.title"))
        heading.font = .systemFont(ofSize: PageHeaderMetrics.titleSize, weight: .semibold)
        heading.setAccessibilityRole(.init(rawValue: "AXHeading"))
        search.placeholderString = T("settings.search.placeholder")
        search.setAccessibilityLabel(T("settings.search.placeholder"))
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.controlSize = .regular
        (search.cell as? NSSearchFieldCell)?.sendsWholeSearchString = false

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        let col = NSTableColumn(identifier: .init("pane"))
        table.addTableColumn(col)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 28
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.backgroundColor = .clear
        table.focusRingType = .none             // the selection says where the keys are
        table.allowsEmptySelection = true
        table.dataSource = self
        table.delegate = self
        table.onTop = { [weak self] in MainActor.assumeIsolated { self?.focusSearch() } }
        table.setAccessibilityLabel(T("settings.window.title"))
        scroll.documentView = table

        let root = NSView()
        for v in [heading, search, scroll] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            // on the line the page's own name is on, beside it
            heading.centerYAnchor.constraint(equalTo: root.topAnchor, constant: PageHeaderMetrics.top + PageHeaderMetrics.row / 2),
            heading.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.edge + Self.inset),
            search.topAnchor.constraint(equalTo: root.topAnchor, constant: PageHeaderMetrics.top + PageHeaderMetrics.row + 12),
            search.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.edge),
            search.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.edge),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.edge),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.edge),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
        search.nextKeyView = table
        view = root
        view.frame = NSRect(x: 0, y: 0, width: SettingsScreen.navWidth, height: 620)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        MainActor.assumeIsolated { rebuild() }
        let nav = SettingsNavigator.shared
        nav.$pane.receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.reflect() } }.store(in: &subs)
        nav.$hits.receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.counts() } }.store(in: &subs)
        nav.$query.receive(on: RunLoop.main).sink { [weak self] q in
            guard let self = self, self.search.stringValue != q else { return }
            self.search.stringValue = q
        }.store(in: &subs)
    }

    /// The pages as the capabilities are now: one whose capability is off is not listed.
    @MainActor func rebuild() {
        guard isViewLoaded else { return }
        let now = SettingsCatalog.settingsPanes.compactMap { SettingsPane(rawValue: $0.id) }.filter(\.shown)
        guard now != panes else { return reflect() }
        panes = now
        syncing = true
        table.reloadData()
        syncing = false
        reflect()
    }

    @MainActor func focusSearch() {
        view.window?.makeFirstResponder(search)
        search.currentEditor()?.selectAll(nil)
    }
    @MainActor func focusList() { view.window?.makeFirstResponder(table) }
    @MainActor func setSearch(_ text: String) {
        search.stringValue = text
        SettingsNavigator.shared.query = text
    }

    /// The selected row follows the page; while searching nothing is selected (the results show).
    @MainActor private func reflect() {
        syncing = true
        defer { syncing = false }
        let nav = SettingsNavigator.shared
        guard !nav.searching, let row = panes.firstIndex(of: nav.pane) else { table.deselectAll(nil); return }
        if table.selectedRow != row { table.selectRowIndexes([row], byExtendingSelection: false) }
    }

    @MainActor private func counts() {
        for (row, p) in panes.enumerated() { (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? SettingsPaneCell)?.set(p) }
        reflect()
    }

    // MARK: search field

    func controlTextDidChange(_ obj: Notification) {
        MainActor.assumeIsolated { SettingsNavigator.shared.query = search.stringValue }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        MainActor.assumeIsolated {
            let nav = SettingsNavigator.shared
            switch sel {
            case #selector(NSResponder.moveDown(_:)):
                if nav.searching { nav.moveSelection(1) } else { focusList() }
                return true
            case #selector(NSResponder.moveUp(_:)):
                if nav.searching { nav.moveSelection(-1); return true }
                return false
            case #selector(NSResponder.insertNewline(_:)):
                guard nav.searching else { return false }
                // "Show 9 more" stays in the search (the field keeps the keys); anything else opens its page
                nav.openSelected()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                // Esc clears the search; with nothing in the field it goes to the pages
                if search.stringValue.isEmpty { focusList() } else { setSearch("") }
                return true
            default:
                return false
            }
        }
    }

    // MARK: the table

    func numberOfRows(in tableView: NSTableView) -> Int { panes.count }
    func tableView(_ t: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("SettingsPaneCell")
        let v = t.makeView(withIdentifier: id, owner: self) as? SettingsPaneCell ?? SettingsPaneCell(id: id)
        MainActor.assumeIsolated { v.set(panes[row]) }
        return v
    }
    func tableView(_ t: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SettingsNavRowView() }
    /// Type "sh" for Shortcuts.
    func tableView(_ t: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? { panes[row].title }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !syncing, panes.indices.contains(table.selectedRow) else { return }
        MainActor.assumeIsolated { SettingsNavigator.shared.go(panes[table.selectedRow]) }
    }
}

/// A page in the navigation: its symbol, its name, and while searching how many of its settings match (dimmed at none).
/// Like the main window's sidebar (system.md §3.3): the name and symbol are not the cell's textField / imageView, which
/// a source list repaints in the accent when selected — the selected page reads in ink on its highlight, never green
/// text. The symbol has no description of its own (the cell's label says the page once).
final class SettingsPaneCell: NSTableCellView {
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")
    let badge = CountPill()

    init(id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        for v in [icon, title, badge] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 6),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    @MainActor func set(_ p: SettingsPane) {
        // nil: not searching; 0: no match here (dimmed)
        let t = p.title, symbol = p.symbol, count = SettingsNavigator.shared.sidebarCount(p)
        title.stringValue = t
        // monochrome: one line weight in the column (the iPhone's screen was a filled slab among outlines)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular).applying(.preferringMonochrome()))
        icon.setAccessibilityElement(false)
        title.setAccessibilityElement(false)
        let dim = count == 0
        title.textColor = dim ? .tertiaryLabelColor : .labelColor
        icon.contentTintColor = dim ? .tertiaryLabelColor : .secondaryLabelColor
        badge.text = count.map { $0 > 0 ? Loc.number($0) : "" } ?? ""
        badge.mint = false
        setAccessibilityLabel([t, badge.text.isEmpty ? nil : badge.text].compactMap { $0 }.joined(separator: ", "))
    }
}
