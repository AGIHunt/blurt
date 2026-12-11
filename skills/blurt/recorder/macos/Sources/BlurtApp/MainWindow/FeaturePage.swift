// A feature's page with its own content and its options (2026-12-11, docs/design/capabilities.md §5): Dictation, Cards,
// Text & Translation and Remote Control each have an Options tab with the settings that are theirs; Settings keeps what is
// global. The page's name and its tabs are one line that stays put while what is under them scrolls, so a tab is under
// the pointer that clicked it and a row reached from a search still says where it is.
//   Cards, Text & Translation, Remote Control   FeaturePage below: one column, 760 pt at most, centred (FullPage.swift)
//   Dictation                                   its header over the list (DictationPageHeader), the options on its edge
// The window knows the tabs as SettingsPlace.Tab (`main`, `options`): MainWindowController.show(tab:of:), tab(of:).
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
    /// Scroll bars that always show take their width from the column under the header: the header gives it up too.
    static var scrollerWidth: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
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
    /// a feature page's Options tab: no title, the page's own column, the rows' text on the title's edge
    case feature
    /// Dictation's Options tab: no title, on the list header's leading edge
    case leading

    var width: CGFloat {
        switch self {
        case .page: return SettingsMetrics.pageWidth
        case .feature: return PageHeaderMetrics.column + 2 * PageHeaderMetrics.margin
        case .leading: return DictationPageHeader.titleInset + SettingsMetrics.pageWidth
        }
    }
    /// the rows' boxes are 12 pt (SettingsMetrics.boxInset) wider than their text on either side
    var leading: CGFloat {
        switch self {
        case .page: return SettingsMetrics.gutter
        case .feature: return PageHeaderMetrics.margin - SettingsMetrics.boxInset
        case .leading: return DictationPageHeader.titleInset - SettingsMetrics.boxInset
        }
    }
    var trailing: CGFloat { self == .leading ? SettingsMetrics.gutter - SettingsMetrics.boxInset : leading }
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

struct FeaturePage<Content: View>: View {
    let pane: SettingsPane
    @ObservedObject var tab: FeatureTab
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                Text(pane.title).font(.system(size: PageHeaderMetrics.titleSize, weight: .semibold)).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                NeutralSegments(items: FeatureTabs.items(pane), selection: $tab.tab, label: T("dictation.lab.tab.label"))
                    .fixedSize()
                Spacer(minLength: 0)
            }
            .frame(height: PageHeaderMetrics.row)
            .frame(maxWidth: PageHeaderMetrics.column)
            .padding(.horizontal, PageHeaderMetrics.margin)
            .frame(maxWidth: .infinity)
            .padding(.trailing, PageHeaderMetrics.scrollerWidth)
            .padding(.top, PageHeaderMetrics.top).padding(.bottom, PageHeaderMetrics.bottom)

            if tab.tab == .options {
                pane.page.environment(\.settingsLayout, .feature)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) { content() }
                            .frame(maxWidth: PageHeaderMetrics.column, alignment: .leading)
                            .padding(.horizontal, PageHeaderMetrics.margin)
                            .padding(.top, 12).padding(.bottom, 32)
                            .frame(maxWidth: .infinity)
                    }
                    .overlay(alignment: .top) { EdgeFade() }
                    .modifier(FlashLanding(place: SettingsPlace(pane.rawValue, .main)) { id in proxy.scrollTo(id, anchor: .top) })
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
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
    let ids: [String]
    var wash = Wash.control
    @ObservedObject private var flash = SettingsFlash.shared
    func body(content: Content) -> some View {
        content
            .background(FlashWash(on: flash.row.map(ids.contains) ?? false)
                .padding(.horizontal, wash == .control ? 10 : 0)
                .padding(.top, wash == .section ? SettingsMetrics.groupGap - 8 : 0).padding(.bottom, wash == .section ? -6 : 0))
            .id(ids.first ?? "")
    }
}

extension View {
    func settingAnchor(_ ids: String..., wash: SettingAnchor.Wash = .control) -> some View { modifier(SettingAnchor(ids: ids, wash: wash)) }
}
