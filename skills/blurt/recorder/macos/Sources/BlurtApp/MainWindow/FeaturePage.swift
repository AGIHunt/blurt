// A feature's page with its own content and its options (2026-12-11, docs/design/capabilities.md §5): Dictation, Cards,
// Text & Translation and Remote Control each have an Settings tab with the settings that are theirs; Settings keeps what is
// global. The page's name and its tabs are one line that stays put while what is under them scrolls, so a tab is under
// the pointer that clicked it and a row reached from a search still says where it is.
//   Every page     its name, its tabs to the right of it and, at the end of the line, what can be done there; under it
//                  one column, 760 pt at most, centred (`featureHeader()`, FullPage.swift). Every Settings tab is this.
//   Dictation      its History and Words are two columns, so their line is over the list (DictationPageHeader); its
//                  Settings tab is as every other's (2026-12-12: it hung off the list's edge, narrower, and with the Lab
//                  on its tabs dropped under the name; tests/test_gui_layout.py compares the pages with each other now)
// The window knows the tabs as SettingsPlace.Tab (`main`, `options`, Dictation's `words`): MainWindowController.show(tab:of:), tab(of:).
import AppKit
import SwiftUI
import BlurtCore

/// The line a page starts with: its name (and tabs), the same height on every full page and on Settings.
enum PageHeaderMetrics {
    static let titleSize: CGFloat = 22
    static let top: CGFloat = 14
    static let row: CGFloat = 28
    /// under the line, before what scrolls (which starts with its own gap: SettingsMetrics.firstTop): enough that a row
    /// scrolled half away doesn't touch the tabs
    static let bottom: CGFloat = 8
    /// a full page's column and its margins (FullPageFrame)
    static let column: CGFloat = 760
    static let margin: CGFloat = 32
    /// Scroll bars that always show take their width from the column under the header: the header gives it up too, and
    /// a page too short to scroll leaves it free (ScrollerEdges.spare), so the column stands in one place on every page.
    static var scrollerWidth: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }
}

/// Where a scroll view's right edge is and where its content's is: what is between them is its scroll bar. Overlay scroll
/// bars take nothing; scroll bars that always show (a mouse, or System Settings) take their width only while the page is
/// longer than the window. The line over a page always gives that width up, so a page that is not scrolling leaves it
/// free too (2026-12-12: found in a VM, which has no trackpad: on Cards, Text & Translation and Remote Control's Settings
/// the name stood 8.5 pt left of the rows, and Dictation's, long enough to scroll, 8.5 pt left of the others). A
/// preference doesn't come out of a ScrollView, so both edges are written in place.
struct ScrollerEdges: Equatable {
    var outer: CGFloat = 0
    var inner: CGFloat = 0
    var bar: CGFloat { outer > 0 && inner > 0 ? max(0, (outer - inner).rounded()) : 0 }
    /// what the content leaves free at its right: the scroll bar's width while it isn't showing
    var spare: CGFloat { max(0, PageHeaderMetrics.scrollerWidth - bar) }
}

extension View {
    /// On a ScrollView: its right edge.
    func scrollerOuterEdge(_ e: Binding<ScrollerEdges>) -> some View {
        background(GeometryReader { g in
            Color.clear.onAppear { e.wrappedValue.outer = g.frame(in: .global).maxX }
                .onChange(of: g.frame(in: .global).maxX) { e.wrappedValue.outer = $0 }
        })
    }
    /// On a ScrollView's content, as wide as the scroll view lets it be: its right edge.
    func scrollerInnerEdge(_ e: Binding<ScrollerEdges>) -> some View {
        background(GeometryReader { g in
            Color.clear.onAppear { e.wrappedValue.inner = g.frame(in: .global).maxX }
                .onChange(of: g.frame(in: .global).maxX) { e.wrappedValue.inner = $0 }
        })
    }
}

/// The names of the features' tabs.
enum FeatureTabs {
    /// The first tab: what the page is for.
    static func main(_ p: SettingsPane) -> String {
        switch p {
        case .dictation, .screenText: return T("feature.tab.history")
        case .cards: return T("feature.tab.all")
        case .remote: return T("feature.tab.devices")
        default: return ""
        }
    }
    static func items(_ p: SettingsPane) -> [(value: SettingsPlace.Tab, title: String)] {
        [(.main, main(p)), (.options, T("feature.tab.options"))]
    }
    static func title(_ p: SettingsPane, _ tab: SettingsPlace.Tab) -> String {
        switch tab {
        case .main: return main(p)
        case .words: return T("dictation.words.tab")
        case .options: return T("feature.tab.options")
        }
    }
}

/// Which tab each feature's page is on, kept while the app runs (a page left on its options is found there again).
/// Dictation has more tabs than these: DictationHistoryModel.tab.
@MainActor
final class FeatureTab: ObservableObject {
    static let cards = FeatureTab(), screenText = FeatureTab(), remote = FeatureTab()
    @Published var tab = SettingsPlace.Tab.main

    static func of(_ p: SettingsPane) -> FeatureTab? {
        switch p {
        case .cards: return cards
        case .screenText: return screenText
        case .remote: return remote
        default: return nil
        }
    }
}

/// How a settings page is laid out where it is.
enum SettingsLayout {
    /// a page of Settings: its own title, its column in the middle of what is beside the navigation
    case page
    /// a feature page's Settings tab: no title, the page's own column, the rows' text on the title's edge
    case feature
    /// a Settings tab beside a page's list (Dictation): no title, the column from the left, the rows' text on the edge
    /// the list's tabs put the page's name — so the name and the tabs never move under the pointer between tabs
    /// (2026-12-12, the founder: History and Words on the left, Settings in the middle, the line jumping between them)
    case split

    var width: CGFloat {
        switch self {
        case .page: return SettingsMetrics.pageWidth
        case .feature: return PageHeaderMetrics.column + 2 * PageHeaderMetrics.margin
        case .split: return PageHeaderMetrics.column + 2 * DictationPageHeader.titleInset
        }
    }
    /// the rows' boxes are 12 pt (SettingsMetrics.boxInset) wider than their text on either side
    var leading: CGFloat {
        switch self {
        case .page: return SettingsMetrics.gutter
        case .feature: return PageHeaderMetrics.margin - SettingsMetrics.boxInset
        case .split: return DictationPageHeader.titleInset - SettingsMetrics.boxInset
        }
    }
    /// where the column sits in what it has
    var alignment: Alignment { self == .split ? .topLeading : .top }
}

private struct SettingsLayoutKey: EnvironmentKey { static let defaultValue = SettingsLayout.page }
extension EnvironmentValues {
    var settingsLayout: SettingsLayout {
        get { self[SettingsLayoutKey.self] }
        set { self[SettingsLayoutKey.self] = newValue }
    }
}

/// A page of Settings' name, over its column: on the line of the navigation's "Settings".
struct SettingsPageTitle: View {
    let title: String
    var body: some View {
        Text(title).font(.system(size: PageHeaderMetrics.titleSize, weight: .semibold)).lineLimit(1)
            .accessibilityAddTraits(.isHeader)
            .frame(height: PageHeaderMetrics.row)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SettingsMetrics.gutter + SettingsMetrics.boxInset)
            .frame(maxWidth: SettingsMetrics.pageWidth)
            .frame(maxWidth: .infinity)
            .padding(.trailing, PageHeaderMetrics.scrollerWidth)
            .padding(.top, PageHeaderMetrics.top).padding(.bottom, PageHeaderMetrics.bottom)
    }
}

extension View {
    /// The line a feature's page starts with, in the page's column: the same place on every feature's page.
    func featureHeader() -> some View {
        frame(height: PageHeaderMetrics.row)
            .frame(maxWidth: PageHeaderMetrics.column)
            .padding(.horizontal, PageHeaderMetrics.margin)
            .frame(maxWidth: .infinity)
            .padding(.trailing, PageHeaderMetrics.scrollerWidth)
            .padding(.top, PageHeaderMetrics.top).padding(.bottom, PageHeaderMetrics.bottom)
    }
}

/// A feature page's name: the same on every page (the layout lint finds it by this id).
struct FeatureTitle: View {
    let title: String
    var body: some View {
        Text(title).font(.system(size: PageHeaderMetrics.titleSize, weight: .semibold)).lineLimit(1).fixedSize()
            .accessibilityAddTraits(.isHeader)
            .headerProbe(.title)
    }
}

/// What the page is for, as buttons at the end of its first line ("Copy Text [⌥C]"): in a narrow window the keycaps go
/// first; the name and the tabs never.
struct FeatureAction: View {
    let title: String
    let key: String
    let help: String
    let keyed: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) { CardsKeyedLabel(title: Look.menuCase(title), key: keyed ? key : "") }
            .buttonStyle(SettingsOutlinedButtonStyle()).help(help).fixedSize()
    }
}

struct FeaturePage<Content: View, Actions: View>: View {
    let pane: SettingsPane
    @ObservedObject var tab: FeatureTab
    /// a search or a link landed on something of the page's that it has to bring into view itself (an AppKit board)
    var reveal: (String) -> Void = { _ in }
    @ViewBuilder var content: () -> Content
    /// at the end of the page's first line, on its own tab; `keyed`: with their keycaps, while there is room
    @ViewBuilder var actions: (_ keyed: Bool) -> Actions
    @State private var edges = ScrollerEdges()

    private func line(keyed: Bool) -> some View {
        HStack(spacing: 16) {
            FeatureTitle(title: pane.title)
            NeutralSegments(items: FeatureTabs.items(pane), selection: $tab.tab, label: T("dictation.lab.tab.label"))
                .fixedSize().headerProbe(.tabs)
            Spacer(minLength: 0)
            if tab.tab == .main { HStack(spacing: 8) { actions(keyed) } }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) { line(keyed: true); line(keyed: false) }
                .featureHeader()

            if tab.tab == .options {
                pane.page.environment(\.settingsLayout, .feature)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) { content() }
                            .frame(maxWidth: PageHeaderMetrics.column, alignment: .leading)
                            .padding(.horizontal, PageHeaderMetrics.margin)
                            .padding(.top, 12).padding(.bottom, 32)
                            .padding(.trailing, edges.spare)
                            .frame(maxWidth: .infinity)
                            .scrollerInnerEdge($edges)
                    }
                    .scrollerOuterEdge($edges)
                    .overlay(alignment: .top) { EdgeFade() }
                    .modifier(FlashLanding(place: SettingsPlace(pane.rawValue, .main)) { id in
                        proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.2))       // clear of the fade under the page's line
                        reveal(id)
                    })
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

extension FeaturePage where Actions == EmptyView {
    init(pane: SettingsPane, tab: FeatureTab, @ViewBuilder content: @escaping () -> Content) {
        self.init(pane: pane, tab: tab, content: content, actions: { _ in EmptyView() })
    }
}

/// Test builds only: where the page's name and tabs are in the window, for the lint that compares the pages
/// (`featureheader` → tests/test_gui_layout.py).
@MainActor
enum FeatureHeaderProbe {
    enum Part: String { case title, tabs }
    static var frames: [Part: CGRect] = [:]
    static var report: [String: [Double]] {
        Dictionary(uniqueKeysWithValues: frames.map { ($0.key.rawValue, [$0.value.minX, $0.value.minY, $0.value.maxX, $0.value.maxY].map { Double($0) }) })
    }
}

extension View {
    func headerProbe(_ p: FeatureHeaderProbe.Part) -> some View {
        background {
            if SettingsGrid.on {
                GeometryReader { g in
                    let f = g.frame(in: .global)
                    Color.clear.onAppear { FeatureHeaderProbe.frames[p] = f }.onChange(of: f) { FeatureHeaderProbe.frames[p] = $0 }
                }
            }
        }
    }
}

/// Rows scrolled up go under the page's fixed line softly instead of being cut by it.
struct EdgeFade: View {
    var body: some View {
        LinearGradient(colors: [Color(nsColor: .textBackgroundColor), Color(nsColor: .textBackgroundColor).opacity(0)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: SettingsMetrics.topFade)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A link or a search landing on a feature page's own content (Dictation's history line, Remote Control's devices):
/// the content is brought into view and washed, as SettingsPage does with a row.
struct FlashLanding: ViewModifier {
    let place: SettingsPlace
    var reveal: (String) -> Void = { _ in }
    func body(content: Content) -> some View {
        content
            .onAppear { look() }
            .onReceive(SettingsFlash.shared.$request) { _ in look() }
    }
    private func look() {
        // (a page that has just appeared is laid out first; @Published speaks before the value is in)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard let r = SettingsFlash.shared.request, r.place == place else { return }
            reveal(r.id)
            SettingsFlash.shared.landed(place)
        }
    }
}

/// Something on a feature's own page that search and links land on (catalogue ids): the wash behind it when they do.
struct SettingAnchor: ViewModifier {
    /// the wash's reach: a line's control has its own padding; a section's starts under the gap above its heading
    enum Wash { case control, section }
    /// (a setting in its menu, one that folds under one of these, washes it too)
    let ids: [String]
    var wash = Wash.control
    @ObservedObject private var flash = SettingsFlash.shared
    func body(content: Content) -> some View {
        content
            .background(FlashWash(on: flash.row.map { ids.contains($0) || SettingsCatalog.entry($0)?.fold.map(ids.contains) == true } ?? false)
                .padding(.horizontal, wash == .control ? 10 : 0)
                .padding(.top, wash == .section ? SettingsMetrics.groupGap - 8 : 0).padding(.bottom, wash == .section ? -6 : 0))
            .id(ids.first ?? "")
    }
}

extension View {
    func settingAnchor(_ ids: String..., wash: SettingAnchor.Wash = .control) -> some View { modifier(SettingAnchor(ids: ids, wash: wash)) }
}
