// Home's "Recent" (MainWindow/HomePage.swift): one timeline of what the user made with the capabilities that are on —
// dictations, cards (hanging and used), text read or translated from the screen (⌥C / ⌥T), recordings with their state
// (Recordings) and items — newest first, grouped by day, cut at a number of rows. The page
// gathers the three lists; what is shown of them is decided here, so it can be tested without the app.
//
//   merge   the three lists as one, newest first, at most `limit` rows. Kinds whose capability is off are left out
//           (their rows are not "recent": the capability is gone from the app). The result also says which kinds had
//           anything at all — each gets a "Show all …" link under the timeline — and which had rows cut. A search shows
//           the links of the kinds it cut (`links`); recordings have no page to go on to, so it never cuts them (`whole`).
//   days    the rows under their days (the day's first moment, in the user's calendar), the order kept.
//   stops   the keyboard's walk over the page (the shortcuts, what stands in a feature's way, the timeline, the links):
//           where the arrows and Tab go from a stop.
import Foundation

public enum HomeFeed {
    public enum Kind: String, CaseIterable, Sendable {
        case dictation, card, screenText = "screen_text", recording, item

        /// The capability a kind of row belongs to: with it off, none of its rows show.
        public var capability: Capability {
            switch self {
            case .dictation: return .dictation
            case .card: return .cards
            case .screenText: return .screenText
            case .recording, .item: return .recording
            }
        }
    }

    /// One row of the timeline. `key` is the thing's own id (a dictation's id, a card's "<batch>#<n>", an item's uid);
    /// `id` is unique across kinds. `source` is the quiet line over the text (the app dictated into, "Snap", an item's
    /// id and project); `text` what was made (the dictation, the card's note, the item's title — "" when there is none).
    public struct Entry: Equatable, Identifiable, Sendable {
        public var kind: Kind
        public var key: String
        public var time: Date
        public var source: String
        public var text: String
        /// a search's: the words around the match, where the row's own line doesn't have it
        public var match: String?

        public var id: String { kind.rawValue + ":" + key }

        public init(kind: Kind, key: String, time: Date, source: String = "", text: String = "", match: String? = nil) {
            self.kind = kind; self.key = key; self.time = time; self.source = source; self.text = text; self.match = match
        }
    }

    public struct Feed: Equatable, Sendable {
        /// newest first, at most the limit
        public var entries: [Entry] = []
        /// the kinds that had rows to show (before the cut), in the capabilities' order: each has a "Show all" link
        public var kinds: [Kind] = []
        /// the kinds some of whose rows were cut
        public var cut: Set<Kind> = []

        public init() {}
        public var isEmpty: Bool { entries.isEmpty }

        /// The kinds with a "Show all" link under the timeline: all it has, and in a search the ones with more to show.
        public func links(searching: Bool) -> [Kind] { searching ? kinds.filter(cut.contains) : kinds }
    }

    public static let limit = 40

    /// The timeline: every list's rows of the kinds whose capability is on, newest first (rows of one moment: in the
    /// capabilities' order, then by key — the order never depends on the lists' own), cut at `limit` — but for the kinds
    /// in `whole`, whose rows all stay.
    public static func merge(dictations: [Entry], cards: [Entry], screenTexts: [Entry] = [], recordings: [Entry] = [], items: [Entry],
                             limit: Int = HomeFeed.limit, whole: Set<Kind> = [], off: Set<Capability> = []) -> Feed {
        let order: [Kind: Int] = [.dictation: 0, .card: 1, .screenText: 2, .recording: 3, .item: 4]
        var seen = Set<String>()
        let all = (dictations + cards + screenTexts + recordings + items)
            .filter { !off.contains($0.kind.capability) }
            .filter { seen.insert($0.id).inserted }          // a card listed as hanging and as used: once
            .sorted { a, b in
                if a.time != b.time { return a.time > b.time }
                if a.kind != b.kind { return (order[a.kind] ?? 0) < (order[b.kind] ?? 0) }
                return a.key < b.key
            }
        var f = Feed()
        f.entries = all.prefix(max(0, limit)) + all.dropFirst(max(0, limit)).filter { whole.contains($0.kind) }
        f.kinds = Kind.allCases.filter { k in all.contains { $0.kind == k } }
        let shown = Dictionary(grouping: f.entries, by: \.kind).mapValues(\.count)
        f.cut = Set(f.kinds.filter { k in (shown[k] ?? 0) < all.filter { $0.kind == k }.count })
        return f
    }

    public struct Day: Equatable, Identifiable, Sendable {
        /// the day's first moment
        public var day: Date
        public var rows: [Entry]
        public var id: Date { day }
    }

    /// The rows under their days, in the order given (newest first in, newest day first out).
    public static func days(_ entries: [Entry], calendar: Calendar = .current) -> [Day] {
        var out: [Day] = []
        for e in entries {
            let d = calendar.startOfDay(for: e.time)
            if let last = out.indices.last, out[last].day == d { out[last].rows.append(e) } else { out.append(Day(day: d, rows: [e])) }
        }
        return out
    }

    // MARK: the keyboard's walk

    /// Somewhere the keyboard can be on the page.
    public enum Stop: Hashable, Sendable {
        /// a shortcut in the row under the search ("dictation", or the action's id)
        case key(String)
        /// the button of a line that says what stands in a feature's way ("Change…"), by the feature's id
        case fix(String)
        /// a link of the page ("Show all dictation"), by its id
        case link(String)
        /// a row of the timeline (Entry.id)
        case entry(String)
    }

    /// The page's stops as it lays them out: the shortcuts in one row, then line by line the fixes, the timeline and the
    /// links that close it.
    public struct Walk: Equatable, Sendable {
        public var keys: [String]
        public var fixes: [String]
        public var entries: [String]
        public var closing: [String]

        public init(keys: [String], fixes: [String] = [], entries: [String] = [], closing: [String] = []) {
            self.keys = keys; self.fixes = fixes; self.entries = entries; self.closing = closing
        }

        /// Under the shortcuts, one stop per line.
        private var below: [Stop] { fixes.map(Stop.fix) + entries.map(Stop.entry) + closing.map(Stop.link) }

        /// Tab's stops: every shortcut and fix, the timeline as one stop (`current`, or its first row), the links.
        public func tabs(current: Stop?) -> [Stop] {
            var out = keys.map(Stop.key) + fixes.map(Stop.fix)
            if case .entry(let id)? = current, entries.contains(id) { out.append(.entry(id)) }
            else if let f = entries.first { out.append(.entry(f)) }
            return out + closing.map(Stop.link)
        }

        public func contains(_ s: Stop) -> Bool {
            switch s {
            case .key(let id): return keys.contains(id)
            case .fix(let id): return fixes.contains(id)
            case .link(let id): return closing.contains(id)
            case .entry(let id): return entries.contains(id)
            }
        }

        /// ↓ / ↑ from `from`, line by line; it never wraps. Nothing chosen yet: ↓ the newest row (what the page is for),
        /// ↑ the last line.
        public func vertical(from: Stop?, down: Bool) -> Stop? {
            guard let from, contains(from) else {
                return down ? entries.first.map(Stop.entry) ?? below.first ?? keys.first.map(Stop.key) : below.last ?? keys.first.map(Stop.key)
            }
            if case .key = from { return down ? below.first ?? from : from }
            guard let i = below.firstIndex(of: from) else { return from }
            let j = i + (down ? 1 : -1)
            if below.indices.contains(j) { return below[j] }
            return down ? from : keys.first.map(Stop.key) ?? from
        }

        /// ← / →: along the shortcuts.
        public func horizontal(from: Stop?, right: Bool) -> Stop? {
            guard case .key(let id)? = from, let i = keys.firstIndex(of: id) else { return from }
            let j = i + (right ? 1 : -1)
            return keys.indices.contains(j) ? .key(keys[j]) : from
        }

        /// Tab / ⇧Tab, round and round.
        public func tab(from: Stop?, forward: Bool) -> Stop? {
            let ts = tabs(current: from)
            guard !ts.isEmpty else { return nil }
            guard let from, let i = ts.firstIndex(of: from) else { return forward ? ts.first : ts.last }
            return ts[(i + (forward ? 1 : ts.count - 1)) % ts.count]
        }

        /// Where the keyboard is after the page changed under it: the same stop while it is still there; a shortcut that
        /// went (its feature is off) or a fix that did its work: the first shortcut; a row that left: the first one.
        public func keep(_ s: Stop?) -> Stop? {
            guard let s else { return nil }
            if contains(s) { return s }
            switch s {
            case .key, .fix: return keys.first.map(Stop.key)
            case .entry: return entries.first.map(Stop.entry)
            case .link: return nil
            }
        }
    }
}
