// A page's tabs, each built the first time it shows and then kept: a switch hides one and shows another, it never
// builds a tab again.
//
// 2026-12-12, the founder: Dictation's History / Words / Settings / Lab took a beat to switch. Measured on the test
// world (12 dictations, 1280 × 800): 50–80 ms to switch and draw, then 35–50 ms more of main-thread work. A `sample`
// put half of it in laying out the Settings tab from scratch (and its DictationSettings asking LaunchServices about
// every running app), a quarter in the History list making its rows again. A kept tab is an NSHostingView of its own:
// hidden, AppKit neither draws it nor hits it nor tabs into it. Views that poll or listen follow `whileShown`, not
// onAppear / onDisappear, which a hidden tab never gets.
import AppKit
import Combine
import SwiftUI

/// Whether a kept tab shows (KeptTabs): what `whileShown` follows.
final class TabShown: ObservableObject {
    @Published var on = true
}

private struct TabShownKey: EnvironmentKey { static let defaultValue: TabShown? = nil }
extension EnvironmentValues {
    var tabShown: TabShown? {
        get { self[TabShownKey.self] }
        set { self[TabShownKey.self] = newValue }
    }
}

extension View {
    /// `start` when the view comes into sight, `stop` when it goes: onAppear / onDisappear, and in a kept tab
    /// (KeptTabs) its showing and hiding too.
    func whileShown(start: @escaping () -> Void, stop: @escaping () -> Void) -> some View {
        modifier(WhileShown(start: start, stop: stop))
    }
}

private struct WhileShown: ViewModifier {
    @Environment(\.tabShown) private var shown
    let start: () -> Void
    let stop: () -> Void
    @State private var running = false

    func body(content: Content) -> some View {
        content
            .onAppear { set(shown?.on ?? true) }
            .onDisappear { set(false) }
            .onReceive(shown.map { $0.$on.dropFirst().eraseToAnyPublisher() } ?? Empty().eraseToAnyPublisher()) { set($0) }
    }

    private func set(_ on: Bool) {
        guard on != running else { return }
        running = on
        if on { start() } else { stop() }
    }
}

/// The tab `tab` shows, out of the ones `make` builds (each once).
struct KeptTabs<Tab: Hashable>: NSViewRepresentable {
    let tab: Tab
    let make: (Tab) -> AnyView

    func makeNSView(context: Context) -> KeptTabsView<Tab> { KeptTabsView() }
    func updateNSView(_ v: KeptTabsView<Tab>, context: Context) { v.show(tab, make) }
}

final class KeptTabsView<Tab: Hashable>: NSView {
    private var pages: [Tab: (view: NSView, shown: TabShown)] = [:]
    private(set) var current: Tab?

    override var isFlipped: Bool { true }

    /// Only the tab that shows follows the column's size: a hidden one is laid out when it shows again, once (the
    /// detail column folding for Settings resized every kept tab, each laid out for a width it wasn't shown at).
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        for v in subviews where !v.isHidden && v.frame != bounds { v.frame = bounds }
    }

    func show(_ tab: Tab, _ make: (Tab) -> AnyView) {
        if pages[tab] == nil {
            let s = TabShown()
            let h = NSHostingView(rootView: AnyView(make(tab).environment(\.tabShown, s)))
            h.sizingOptions = []          // the column sizes the tab, not the tab's content
            h.frame = bounds
            addSubview(h)
            pages[tab] = (h, s)
        }
        guard current != tab else { return }
        current = tab
        for (t, p) in pages where t != tab && !p.view.isHidden {
            // what had the keyboard there lets it go, as when the tab was taken out of the window (never to its next
            // key view, which could be anywhere)
            if let w = window, let r = w.firstResponder as? NSView, r.isDescendant(of: p.view) { w.makeFirstResponder(nil) }
            p.view.isHidden = true
            p.shown.on = false
        }
        if let p = pages[tab] {
            if p.view.frame != bounds { p.view.frame = bounds }      // the size it missed while hidden
            p.view.isHidden = false
            p.shown.on = true
        }
    }
}
