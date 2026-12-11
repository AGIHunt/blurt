// Home's views (HomePage.swift has the page, its model and the keyboard). One grid for the whole column: the cards' outer
// edges, the line under them and the day headings on the title's edge; a timeline row's glyph there too, its text 10 pt
// after the 18 pt slot, its time on the column's right edge.
import AppKit
import SwiftUI
import BlurtCore

enum HomeMetrics {
    static let inset = SettingsMetrics.boxInset
    static let slot = SettingsMetrics.iconSlot
    static let gap = SettingsMetrics.iconGap
    static let cardGap: CGFloat = 10
    static let cardInset: CGFloat = 12
    /// The least a card is wide: the widest of the features' names whole, in this language.
    static let cardLeast: CGFloat = {
        let font = NSFont.systemFont(ofSize: SettingsMetrics.titleSize - 0.5, weight: .semibold)
        let names = Capability.allCases.map { (T("feature.\($0.rawValue)") as NSString).size(withAttributes: [.font: font]).width }
        return ceil(max(names.max() ?? 0, 104)) + 2 * cardInset
    }()
    /// the timeline's trailing column: a time, or the row's button under the pointer
    static let timeWidth: CGFloat = 56
    static let thumb = CGSize(width: 56, height: 40)
}

struct HomeView: View {
    @ObservedObject var m: HomeModel

    var body: some View {
        FullPageFrame(title: T("home.title")) {
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 0) {
                    if !m.cards.isEmpty { HomeCards(m: m) }
                    if !m.off.isEmpty { HomeOff(m: m) }
                    if m.feed.isEmpty { HomeEmpty(m: m) } else { HomeRecent(m: m) }
                }
                // the keyboard moved somewhere out of sight: just far enough to show it
                .onChange(of: m.reveal?.seq) { _ in
                    if let s = m.reveal?.stop { proxy.scrollTo(s) }
                }
            }
        }
    }
}

// MARK: - small pieces

/// A text button in brand ink (system.md §3.3 "links"): the fix on a card, the links under the cards and the timeline.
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

/// "6" in the mint pill: the count of new items (CountPill in the sidebar).
private struct NewPill: View {
    let count: Int
    var body: some View {
        Text("\(count)").font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(Color.brandOn)
            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 16)
            .background(Capsule().fill(Color.brandFill))
    }
}

// MARK: - the features

/// The cards, as many in a row as fit with every name whole, all as tall as the tallest of their row.
struct HomeCards: View {
    @ObservedObject var m: HomeModel
    @State private var width = PageHeaderMetrics.column

    var body: some View {
        let n = HomeFeed.columns(cards: m.cards.count, width: width, least: HomeMetrics.cardLeast, gap: HomeMetrics.cardGap)
        let rows = stride(from: 0, to: m.cards.count, by: n).map { Array(m.cards[$0..<min($0 + n, m.cards.count)]) }
        VStack(spacing: HomeMetrics.cardGap) {
            ForEach(rows, id: \.first?.id) { row in
                HStack(alignment: .top, spacing: HomeMetrics.cardGap) {
                    ForEach(row) { c in HomeCardView(m: m, card: c).id(HomeFeed.Stop.card(c.capability)) }
                    // a row with room left keeps the columns
                    ForEach(row.count..<n, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity).frame(height: 1) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .background(GeometryReader { g in
            Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { w in width = w }
        })
        .onAppear { m.columns = n }
        .onChange(of: n) { v in m.columns = v }
        .accessibilityElement(children: .contain)
    }
}

/// One feature: its glyph and name, its keys, then the one thing there is to say — what it does until it was used, who is
/// connected, what waits, or what stands in its way with the button that fixes it.
struct HomeCardView: View {
    @ObservedObject var m: HomeModel
    let card: HomeCard
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = card.capability, stop = HomeFeed.Stop.card(c)
        let ring = m.keyboard && m.focused, pointed = m.pointed == stop
        let shape = RoundedRectangle(cornerRadius: SettingsMetrics.boxRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: card.glyph).font(.system(size: 16)).foregroundStyle(Color.brandInk)
                .frame(height: 18)
                .accessibilityHidden(true)
            Text(card.name).font(.system(size: SettingsMetrics.titleSize - 0.5, weight: .semibold)).lineLimit(1)
                .padding(.top, 9)
            // (a key that doesn't work is named in the words under it, not shown as if it did)
            if !card.keys.isEmpty, card.tone != .trouble {
                // two keys side by side; longer ones (⌥⇧A, the keys before 1.0.5, or the user's own) one under the other
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { keycaps }
                    VStack(alignment: .leading, spacing: 5) { keycaps }
                }
                .padding(.top, 7)
            }
            if !card.text.isEmpty || card.pill != nil { words.padding(.top, 7) }
            if let f = card.fix {
                Button { m.fix(c) } label: {
                    // where it doesn't fit on one line, its size goes under it, without the dot between them
                    ViewThatFits(in: .horizontal) {
                        Text(f).fixedSize()
                        Text(f.replacingOccurrences(of: " · ", with: "\n"))
                    }
                }
                    .buttonStyle(HomeLinkStyle())
                    .multilineTextAlignment(.leading)
                    .font(.system(size: SettingsMetrics.detailSize))
                    .fixedSize(horizontal: false, vertical: true)
                    .help(card.text.isEmpty ? card.tip ?? "" : "")
                    .homeRing(ring && m.cursor == .fix(c), RoundedRectangle(cornerRadius: 4, style: .continuous), outset: 3)
                    .padding(.top, card.text.isEmpty ? 7 : 3)
                    .id(HomeFeed.Stop.fix(c))
            }
        }
        .padding(HomeMetrics.cardInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(shape.fill(Color.primary.opacity((scheme == .dark ? 0.045 : 0.028) + (pointed ? 0.03 : 0))))
        .overlay(shape.strokeBorder(Color.primary.opacity(scheme == .dark ? 0.1 : 0.07), lineWidth: 1 / max(scale, 1)).allowsHitTesting(false))
        .homeRing(ring && m.cursor == stop, shape, outset: 1)
        .contentShape(shape)
        .onTapGesture { m.open(c) }
        .onHover { inside in
            if inside { m.pointed = stop } else if m.pointed == stop { m.pointed = nil }
        }
        .contextMenu { Button(c == .recording ? T("home.card.settings", T("settings.kit.recording")) : T("home.card.options", card.name)) { m.settings(card) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { m.open(c) }
    }

    private var keycaps: some View {
        ForEach(Array(card.keys.enumerated()), id: \.offset) { _, k in
            KeyCaps(k.caps, size: 11).fixedSize().opacity(k.dim ? 0.4 : 1)
                .help(k.tip)
                .accessibilityLabel(k.caps.joined(separator: " ") + ", " + k.tip)
        }
    }

    @ViewBuilder private var words: some View {
        if let more = card.more {
            ViewThatFits(in: .horizontal) {
                fact(card.text + " · " + more, pill: card.pill).fixedSize()
                VStack(alignment: .leading, spacing: 3) { fact(card.text, pill: card.pill); fact(more, pill: nil) }
            }
        } else { fact(card.text, pill: card.pill) }
    }

    private func fact(_ text: String, pill: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let n = pill { NewPill(count: n) }
            Text(text).font(.system(size: SettingsMetrics.detailSize))
                .foregroundStyle(card.tone == .trouble ? AnyShapeStyle(Color.brandAttnInk) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
                .help(card.tip ?? "")
        }
    }
}

/// "Off: Recording & Items  Manage…": what was turned off, said once, and the way to its switch.
struct HomeOff: View {
    @ObservedObject var m: HomeModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(T("home.off", m.off.map { T("feature.\($0.rawValue)") }.joined(separator: T("home.off.sep")))).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(T("home.off.manage")) { m.link("manage") }
                .buttonStyle(HomeLinkStyle())
                .fixedSize()
                .homeRing(m.keyboard && m.focused && m.cursor == .link("manage"), RoundedRectangle(cornerRadius: 4, style: .continuous), outset: 3)
                .id(HomeFeed.Stop.link("manage"))
        }
        .font(.system(size: SettingsMetrics.detailSize))
        .padding(.top, m.cards.isEmpty ? 0 : 12)
    }
}

// MARK: - recent

struct HomeRecent: View {
    @ObservedObject var m: HomeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(m.days) { day in
                // a day over its rows is the page's section heading: what is under it says it is recent
                Text(DictationHistoryModel.dayTitle(day.day)).font(.system(size: SettingsMetrics.headerSize, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, HomeMetrics.inset)
                    .padding(.top, 26).padding(.bottom, 4)
                ForEach(day.rows) { e in
                    HomeEntryRow(m: m, e: e).id(HomeFeed.Stop.entry(e.id))
                }
            }
            HStack(spacing: 18) {
                ForEach(m.closing, id: \.id) { l in
                    Button(l.title) { m.link(l.id) }
                        .buttonStyle(HomeLinkStyle())
                        .homeRing(m.keyboard && m.focused && m.cursor == .link(l.id), RoundedRectangle(cornerRadius: 4, style: .continuous), outset: 3)
                        .id(HomeFeed.Stop.link(l.id))
                }
            }
            .font(.system(size: SettingsMetrics.detailSize))
            .padding(.leading, HomeMetrics.inset + HomeMetrics.slot + HomeMetrics.gap)
            .padding(.top, 14)
        }
        // the rows' hover wash reaches out past the column, their glyphs stay on the title's edge (as on Text & Translation)
        .padding(.horizontal, -HomeMetrics.inset)
    }
}

/// A row of the timeline, one grammar for every kind: the mark (the app dictated into, the snap or voice-note glyph, the
/// read or translate glyph, the item's kind), a quiet line saying where it is from, what was made in up to two lines, a card's picture,
/// and the time — under the pointer the row's button instead (Copy, or Open for an item; a check for 1.2 s once copied).
struct HomeEntryRow: View {
    @ObservedObject var m: HomeModel
    let e: HomeFeed.Entry

    var body: some View {
        let stop = HomeFeed.Stop.entry(e.id)
        let selected = m.cursor == stop, pointed = m.pointed == stop, copied = m.copied == e.id
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        // a card's line is centred on its picture; a text row hangs from its first line
        let hasThumb = e.kind == .card && m.thumb(e.key) != nil
        HStack(alignment: hasThumb ? .center : .top, spacing: HomeMetrics.gap) {
            mark.frame(width: HomeMetrics.slot, height: 16)
            VStack(alignment: .leading, spacing: 2) {
                if e.text.isEmpty {
                    // a snap without a note: its name is all the row says, so it is said in the text's ink
                    Text(e.source).font(.system(size: 13)).foregroundStyle(recFailed ? Color.brandAttnInk : Color.primary)
                        .lineLimit(1).frame(minHeight: 16)
                } else {
                    Text(e.source).font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(recFailed ? Color.brandAttnInk : Color.secondary).lineLimit(1)
                        .frame(minHeight: 16)
                    if isFailed {
                        // not recognised, recording kept: said in the attention ink, Retry is the row's action
                        Text(m.retrying.contains(e.key) ? T("home.entry.retrying") : e.text).font(.system(size: 13))
                            .foregroundStyle(Color.brandAttnInk).lineLimit(1)
                    } else {
                        Text(e.text).font(.system(size: 13)).lineLimit(2).truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 12)
            if e.kind == .card, let t = m.thumb(e.key) {
                Image(decorative: t, scale: 1).resizable().interpolation(.high)
                    .frame(width: HomeMetrics.thumb.width, height: HomeMetrics.thumb.height)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            }
            ZStack(alignment: hasThumb ? .trailing : .topTrailing) {
                Text(DictationHistoryModel.time(e.time)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize()
                    .frame(minHeight: 16)
                    .opacity(pointed || copied ? 0 : 1)
                if pointed || copied {
                    Button { m.primary(e.id) } label: {
                        ZStack {
                            Text(action).opacity(copied ? 0 : 1)
                            if copied {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.brandOk)
                            }
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .offset(y: hasThumb ? 0 : -3)
                    .help(copied ? T("main.dictation.copied") : action)
                    .accessibilityLabel(copied ? T("main.dictation.copied") : action)
                }
            }
            .frame(width: HomeMetrics.timeWidth, alignment: hasThumb ? .trailing : .topTrailing)
        }
        .padding(.horizontal, HomeMetrics.inset).padding(.vertical, hasThumb ? 5 : 7)
        .background(shape.fill(selected ? (m.focused ? Color.brandTint : Color.primary.opacity(0.06)) : Color.primary.opacity(pointed ? 0.035 : 0)))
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

    @ViewBuilder private var mark: some View {
        switch e.kind {
        case .dictation:
            DictationAppIcon(bundle: m.dictations[e.key]?.bundle, name: e.source, size: 16)
        case .card:
            Image(nsImage: (m.shots[e.key]?.kind == .voice ? BlurtIcon.mic : BlurtIcon.snap).image(size: 15))
                .renderingMode(.template).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        case .screenText:
            ScreenTextMark(translated: m.screenTexts[e.key]?.translated ?? false)
        case .recording:
            Image(nsImage: Look.symbol("video", T("main.rec.kind"), size: 13) ?? NSImage())
                .renderingMode(.template).foregroundStyle(.secondary).accessibilityHidden(true)
        case .item:
            Image(nsImage: Look.kindImage(m.items[e.key]?.kind ?? "note", size: 16)).accessibilityHidden(true)
        }
    }
}

// MARK: - nothing made yet

/// Peep and one line: the cards above say what each feature does and its key.
struct HomeEmpty: View {
    @ObservedObject var m: HomeModel

    var body: some View {
        VStack(spacing: 0) {
            MascotImage(clip: .idle, size: 64).frame(width: 64, height: 64).accessibilityHidden(true)
            Text(T(m.cards.isEmpty ? "home.empty.all_off" : "home.empty.title"))
                .font(.system(size: EmptyState.titleSize, weight: .semibold))
                .padding(.top, EmptyState.markToTitle)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 72)
    }
}
