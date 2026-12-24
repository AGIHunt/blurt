// Home's views (HomePage.swift has the page, its model and the keyboard). One edge for the whole column: the search, the
// shortcuts, the day headings and the rows' words start on it; the times end on its right edge.
import AppKit
import SwiftUI
import BlurtCore

enum HomeMetrics {
    /// Text & Translation's rows (ScreenTextPage)
    static let inset = SettingsMetrics.boxInset
    static let slot = SettingsMetrics.iconSlot
    static let gap = SettingsMetrics.iconGap

    /// the rows' hover wash reaches this far past the column
    static let reach: CGFloat = 10
    /// the timeline's trailing column: a time, or the row's button under the pointer
    static let timeWidth: CGFloat = 64
    static let thumb = CGSize(width: 86, height: 50)
    static let rowHeight: CGFloat = 62
}

struct HomeView: View {
    @ObservedObject var m: HomeModel

    var body: some View {
        GeometryReader { box in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HomeSearch(m: m).frame(height: 40)
                            .overlay(alignment: .trailing) {
                                if m.query.isEmpty {
                                    KeyCaps(["⌘", "F"], size: 10).padding(.trailing, 11).allowsHitTesting(false).accessibilityHidden(true)
                                }
                            }
                        if !m.searching {
                            if !m.keys.isEmpty { HomeKeys(m: m).padding(.top, 16) }
                            if !m.troubles.isEmpty { HomeTroubles(m: m).padding(.top, 14) }
                        }
                        if m.feed.isEmpty { HomeEmpty(m: m, room: box.size.height) } else { HomeRecent(m: m) }
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.horizontal, 32)
                    .padding(.top, 14)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity)
                }
                // the keyboard moved somewhere out of sight: just far enough to show it
                .onChange(of: m.reveal?.seq) { _ in
                    if let s = m.reveal?.stop { proxy.scrollTo(s) }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

// MARK: - the search

final class HomeSearchField: SearchField {
    /// The keyboard goes to the field, what it holds selected.
    func take() {
        window?.makeFirstResponder(self)
        currentEditor()?.selectedRange = NSRange(location: 0, length: (stringValue as NSString).length)
    }
}

private struct HomeSearch: NSViewRepresentable {
    @ObservedObject var m: HomeModel

    func makeCoordinator() -> Coordinator { Coordinator(m) }
    func makeNSView(context: Context) -> HomeSearchField {
        let f = HomeSearchField(large: true)
        f.placeholderString = T("home.search")
        f.setAccessibilityLabel(T("home.search"))
        f.sendsSearchStringImmediately = true
        f.delegate = context.coordinator
        f.target = context.coordinator
        f.action = #selector(Coordinator.sent(_:))
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        m.field = f
        return f
    }
    func updateNSView(_ f: HomeSearchField, context: Context) { if f.stringValue != m.query { f.stringValue = m.query } }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        let m: HomeModel
        init(_ m: HomeModel) { self.m = m }
        @objc func sent(_ f: NSSearchField) { m.query = f.stringValue }
        func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSSearchField { m.query = f.stringValue } }
        /// ↓ or ↩ go into the results, Esc empties the field and goes back to the page: the window's list search.
        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            switch sel {
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)): m.leaveSearch(into: true)
            case #selector(NSResponder.cancelOperation(_:)): m.query = ""; m.leaveSearch(into: false)
            default: return false
            }
            return true
        }
    }
}

// MARK: - small pieces

/// A text button in brand ink (system.md §3.3 "links"): the fix of what stands in the way, the links under the timeline.
struct HomeLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }

    private struct Label: View {
        let configuration: Configuration
        @State private var hover = false
        var body: some View {
            configuration.label
                .foregroundStyle(Color.brandInk)
                .underline(hover)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

extension View {
    /// The keyboard is here: the accent ring just outside the shape (the system's focus ring, drawn by the page
    /// because its key view holds the keyboard for every stop).
    func homeRing<S: Shape>(_ on: Bool, _ shape: S, outset: CGFloat = 2) -> some View {
        overlay {
            if on { shape.stroke(Color.brandAccent.opacity(0.6), lineWidth: 3).padding(-outset).allowsHitTesting(false) }
        }
    }
}

// MARK: - the shortcuts

/// The shortcuts with their names, spread over the column; in a narrow window in rows of three.
private struct HomeKeys: View {
    @ObservedObject var m: HomeModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(m.keys) { k in
                    if k.id != m.keys.first?.id { Spacer(minLength: 16) }
                    HomeKeyButton(m: m, key: k)
                }
                // (a few of them stay together at the start instead of standing apart)
                if m.keys.count < 5 { Spacer(minLength: 0).layoutPriority(-1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 12) {
                ForEach(m.keys) { HomeKeyButton(m: m, key: $0) }
            }
        }
    }
}

private struct HomeKeyButton: View {
    @ObservedObject var m: HomeModel
    let key: HomeKey

    var body: some View {
        let stop = HomeFeed.Stop.key(key.id)
        Button { m.press(key.id) } label: { EmptyView() }
            .buttonStyle(Style(key: key, ring: m.keyboard && m.focused && m.cursor == stop))
            .help(key.tip)
            .accessibilityLabel(key.name + ", " + key.caps.joined(separator: " "))
            .id(stop)
    }

    /// The drawn key goes down with the click.
    private struct Style: ButtonStyle {
        let key: HomeKey
        let ring: Bool
        func makeBody(configuration c: Configuration) -> some View {
            HStack(spacing: 8) {
                KeyCaps(key.caps, size: 13, tone: key.tone, pressed: c.isPressed)
                Text(key.name).font(.system(size: 13)).lineLimit(1).fixedSize().foregroundStyle(key.dim ? .secondary : .primary)
            }
            .contentShape(Rectangle())
            .homeRing(ring, RoundedRectangle(cornerRadius: 7, style: .continuous), outset: 4)
        }
    }
}

// MARK: - what stands in the way

private struct HomeTroubles: View {
    @ObservedObject var m: HomeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(m.troubles) { t in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(t.text).monospacedDigit().foregroundStyle(t.quiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.brandAttnInk))
                        .fixedSize(horizontal: false, vertical: true)
                        .help(t.tip ?? "")
                    Button(t.fix) { m.fix(t.id) }
                        .buttonStyle(HomeLinkStyle())
                        .fixedSize()
                        .homeRing(m.keyboard && m.focused && m.cursor == .fix(t.id), RoundedRectangle(cornerRadius: 4, style: .continuous), outset: 3)
                        .id(HomeFeed.Stop.fix(t.id))
                }
            }
        }
        .font(.system(size: 13))
    }
}

// MARK: - recent

struct HomeRecent: View {
    @ObservedObject var m: HomeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(m.days) { day in
                // a day over its rows is the page's section heading: what is under it says it is recent
                Text(DictationHistoryModel.dayTitle(day.day)).font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 26).padding(.bottom, 4)
                ForEach(day.rows) { e in
                    HomeEntryRow(m: m, e: e, first: e.id == day.rows.first?.id).id(HomeFeed.Stop.entry(e.id))
                }
            }
            if !m.closing.isEmpty {
                HStack(spacing: 18) {
                    ForEach(m.closing, id: \.id) { l in
                        Button(l.title) { m.link(l.id) }
                            .buttonStyle(HomeLinkStyle())
                            .homeRing(m.keyboard && m.focused && m.cursor == .link(l.id), RoundedRectangle(cornerRadius: 4, style: .continuous), outset: 3)
                            .id(HomeFeed.Stop.link(l.id))
                    }
                }
                .font(.system(size: SettingsMetrics.detailSize))
                .padding(.top, 16)
            }
        }
    }
}

/// A row of the timeline, one grammar for every kind: what was made (one line, two for a long dictation), under it what it
/// is and where from, a card's picture, and the time — under the pointer the row's button instead (Copy, or Open for an
/// item; a check for 1.2 s once copied).
struct HomeEntryRow: View {
    @ObservedObject var m: HomeModel
    let e: HomeFeed.Entry
    var first = false

    var body: some View {
        let stop = HomeFeed.Stop.entry(e.id)
        let selected = m.cursor == stop, pointed = m.pointed == stop, copied = m.copied == e.id
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                title
                HStack(spacing: 5) {
                    mark
                    Text(source).font(.system(size: 12.5)).lineLimit(1).layoutPriority(1)
                        .foregroundStyle(recFailed ? AnyShapeStyle(Color.brandAttnInk) : AnyShapeStyle(.secondary))
                    if let x = e.match { Text(marked(x)).font(.system(size: 12.5)).lineLimit(1).foregroundStyle(.secondary).padding(.leading, 6) }
                }
            }
            Spacer(minLength: 12)
            if e.kind == .card, let t = m.thumb(e.key) {
                Image(decorative: t, scale: 1).resizable().interpolation(.high)
                    .frame(width: HomeMetrics.thumb.width, height: HomeMetrics.thumb.height)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            }
            ZStack(alignment: .trailing) {
                Text(DictationHistoryModel.time(e.time)).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize()
                    .opacity(pointed || copied ? 0 : 1)
                if pointed || copied {
                    Button { m.primary(e.id) } label: {
                        ZStack {
                            Text(action).opacity(copied ? 0 : 1)
                            if copied {
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.brandOk)
                            }
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help(copied ? T("main.dictation.copied") : action)
                    .accessibilityLabel(copied ? T("main.dictation.copied") : action)
                }
            }
            .frame(minWidth: HomeMetrics.timeWidth, alignment: .trailing)
        }
        .padding(.vertical, 6)
        .frame(minHeight: HomeMetrics.rowHeight)
        .overlay(alignment: .top) { if !first { Color.primary.opacity(0.09).frame(height: 1) } }
        .background(shape.fill(selected ? (m.focused ? Color.brandTint : Color.primary.opacity(0.06)) : Color.primary.opacity(pointed ? 0.035 : 0))
            .padding(.horizontal, -HomeMetrics.reach))
        .contentShape(Rectangle())
        .gesture(TapGesture(count: 2).onEnded { m.primary(e.id) })
        .simultaneousGesture(TapGesture().onEnded { m.select(stop, keyboard: false) })
        .onHover { inside in
            if inside { m.pointed = stop } else if m.pointed == stop { m.pointed = nil }
        }
        .contextMenu {
            if let r = rec {
                // what the recording's row offers in its state, Dismiss last on its own
                let acts = Recordings.actions(r, agent: m.recAgent)
                ForEach(acts.filter { $0 != .dismiss }, id: \.self) { a in Button(RecordingLook.label(a, r)) { RecordingLook.run(a, r) } }
                if acts.contains(.dismiss) {
                    Divider()
                    Button(RecordingLook.label(.dismiss)) { RecordingLook.run(.dismiss, r) }
                }
            } else {
                Button(action) { m.select(stop, keyboard: false); m.primary(e.id) }
                if e.kind == .item { Button(T("home.entry.copy_title")) { m.copy(e.id) } }
                Divider()
                Button(all.title) { m.link(all.id) }
            }
        }
        .help(rec.flatMap(RecordingLook.stateDetail) ?? "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { m.primary(e.id) }
        .accessibilityAction(named: action) { m.copy(e.id) }
    }

    @ViewBuilder private var title: some View {
        let font = Font.system(size: 15)
        if isFailed {
            // not recognised, recording kept: said in the attention ink, Retry is the row's action
            Text(m.retrying.contains(e.key) ? T("home.entry.retrying") : e.text).font(font).foregroundStyle(Color.brandAttnInk).lineLimit(1)
        } else if e.text.isEmpty {
            // a snap nothing was said about: its picture says what it is
            Text(T("home.entry.no_note")).font(font).foregroundStyle(.secondary).lineLimit(1)
        } else {
            Text(marked(e.text)).font(font).lineLimit(2).truncationMode(.tail).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A search's words, tinted where they stand.
    private func marked(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        guard m.searching else { return a }
        for t in CardsPageRules.terms(m.query) {
            var from = a.startIndex
            while let r = a[from...].range(of: t, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) {
                a[r].backgroundColor = Color.brandTint
                a[r].foregroundColor = .primary
                from = r.upperBound
            }
        }
        return a
    }

    /// "Dictation · Notes", "Snap", "Copy text · Safari", "BA-1 · orbit-web".
    private var source: String { e.kind == .dictation ? T("home.key.dictation") + " · " + e.source : e.source }

    private var isFailed: Bool { e.kind == .dictation && m.failed.contains(e.key) }
    private var rec: Recordings.Row? { e.kind == .recording ? m.recordings[e.key] : nil }
    /// a recording whose organising didn't finish: its quiet line in the attention ink
    private var recFailed: Bool { if case .failed? = rec?.state { return true } else { return false } }

    private var action: String {
        if let r = rec { return RecordingLook.homeAction(r, agent: m.recAgent).map { RecordingLook.label($0, r) } ?? T("home.entry.open") }
        return isFailed ? T("home.entry.retry") : e.kind == .item ? T("home.entry.open") : T("dictation.history.copy")
    }

    private var all: (id: String, title: String) {
        switch e.kind {
        case .dictation: return ("all.dictation", T("home.all.dictation"))
        case .card: return ("all.cards", T("home.all.cards"))
        case .screenText: return ("all.screen_text", T("home.all.screen_text"))
        case .recording, .item: return ("all.items", T("home.all.items"))
        }
    }

    /// before the quiet line: the app dictated into, or the item's kind (the others are said in words)
    @ViewBuilder private var mark: some View {
        switch e.kind {
        case .dictation: DictationAppIcon(bundle: m.dictations[e.key]?.bundle, name: e.source, size: 16)
        case .item: Image(nsImage: Look.kindImage(m.items[e.key]?.kind ?? "note", size: 14)).accessibilityHidden(true)
        default: EmptyView()
        }
    }
}

// MARK: - nothing to list

/// Nothing made yet: the key to press and what comes of it. With words in the search: nothing found.
struct HomeEmpty: View {
    @ObservedObject var m: HomeModel
    /// the page's height: the words sit a little above its middle
    let room: CGFloat

    var body: some View {
        VStack(spacing: 10) {
            Text(title).font(.system(size: m.searching ? EmptyState.titleSize : pressing ? 28 : 17,
                                     weight: m.searching ? .regular : pressing ? .bold : .semibold))
                .foregroundStyle(m.searching ? .secondary : .primary)
                .multilineTextAlignment(.center)
            if let d = detail { Text(d).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.top, max(72, room * 0.26))
    }

    /// The page's one large line is a key to press. With dictation off, or not ready to hear, there is none yet: what
    /// stands in the way is said above, so the line is a quiet one.
    private var pressing: Bool {
        Capability.dictation.isOn && !m.troubles.contains { $0.capability == .dictation }
            && !(DictationModels.shared.asr?.selected == AppleSpeech.modelID && AppleSpeech.waitsForFiles)
    }
    private var title: String {
        if m.searching { return T("home.search.none") }
        if Capability.allCases.allSatisfy({ !$0.isOn }) { return T("home.empty.all_off") }
        return pressing
            ? T(Dictation.mode == .hold ? "home.empty.press_hold" : "home.empty.press", pressing: Dictation.keyCaps.joined(separator: " ")) : T("home.empty.title")
    }
    private var detail: String? {
        // it names what dictation and cards leave here: with either off, the title says enough
        !m.searching && Capability.dictation.isOn && Capability.cards.isOn ? T("home.empty.detail") : nil
    }
}
