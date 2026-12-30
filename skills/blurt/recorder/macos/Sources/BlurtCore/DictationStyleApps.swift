// The style of each app (docs/design/dictation.md §Styles): the list in Settings → Dictation, and the same setting in a
// dictation's detail. Both write record.dictation.styles.apps through `set`. Pure, unit-tested (DictationStyleAppsTests).
import Foundation

public enum DictationStyleApps {
    /// An app dictated into, from the history.
    public struct Used: Equatable {
        public var bundle: String
        /// its name as the newest of its dictations has it
        public var name: String?
        public var takes: Int
        public init(bundle: String, name: String?, takes: Int) { self.bundle = bundle; self.name = name; self.takes = takes }
    }

    /// The apps the user dictates into, most used first (as often: the one used last first). Takes that typed nothing
    /// don't count. `entries`: newest first, as the history gives them.
    public static func ranked(_ entries: [DictationEntry], where keep: (String) -> Bool = { _ in true }) -> [Used] {
        var order: [String] = []
        var by: [String: Used] = [:]
        for e in entries where !e.text.isEmpty {
            guard let b = e.bundle, !b.isEmpty else { continue }
            if by[b] == nil { order.append(b); by[b] = Used(bundle: b, name: e.app, takes: 0) }
            by[b]?.takes += 1
            if by[b]?.name == nil { by[b]?.name = e.app }
        }
        return order.filter(keep).compactMap { by[$0] }.enumerated()
            .sorted { a, b in a.element.takes != b.element.takes ? a.element.takes > b.element.takes : a.offset < b.offset }
            .map(\.element)
    }

    /// How many of the most used apps show without asking for more.
    public static let top = 5

    public struct Rows: Equatable {
        /// always there
        public var shown: [String]
        /// behind "More apps"
        public var more: [String]
        public init(shown: [String], more: [String]) { self.shown = shown; self.more = more }
    }

    /// The list: the most used apps and every app with a style of its own, the used ones in their order, then the
    /// others (`added`, the apps picked on this visit, last). An app whose style was changed on this visit (`kept`)
    /// stays where it is, so a row never leaves from under the pointer. One app alone is never put behind "More apps".
    public static func rows(used: [String], config: DictationStyleConfig, kept: Set<String> = [], added: [String] = []) -> Rows {
        let mine = Set(config.apps.keys).union(kept).union(added)
        var shown: [String] = [], more: [String] = []
        for (i, b) in used.enumerated() { if i < top || mine.contains(b) { shown.append(b) } else { more.append(b) } }
        if more.count == 1 { shown = used; more = [] }
        let never = mine.subtracting(used)
        return Rows(shown: shown + never.subtracting(added).sorted() + added.filter(never.contains), more: more)
    }

    /// The style an app has without one of its own: its category's, else the default.
    public static func inherited(_ bundle: String, _ config: DictationStyleConfig) -> DictationStyle {
        var c = config
        c.apps[bundle] = nil
        return DictationStyleRouter.decide(config: c, bundle: bundle).style
    }

    /// The styles in effect. With polish off (Verbatim chosen when nothing had a style of its own) every app is
    /// Verbatim, whatever is still stored for it.
    public static func effective(_ config: DictationStyleConfig, polishOff: Bool) -> DictationStyleConfig {
        guard polishOff else { return config }
        var c = config
        c.fallback = .verbatim
        c.categories = c.categories.filter { !$0.value.polishes }
        c.apps = c.apps.filter { !$0.value.polishes }
        return c
    }

    /// An app's own style (nil: back to the one it would have without): the styles to store, and record.dictation.polish
    /// (nil = unset, polish on). A polishing style turns polish on for that app alone: the default stays Verbatim, and
    /// styles that were stored but not in effect don't come back with it. A style set here is the user's, not learned.
    public static func set(_ s: DictationStyle?, for bundle: String, in config: DictationStyleConfig, polishOff: Bool)
        -> (config: DictationStyleConfig, polish: String?) {
        let turnsOn = polishOff && s?.polishes == true
        var c = turnsOn ? effective(config, polishOff: true) : config
        c.apps[bundle] = s
        c.learned.remove(bundle)
        let off = polishOff ? !turnsOn : c.fallback == .verbatim && !c.polishesSomewhere
        return (c, off ? "off" : nil)
    }
}

extension DictationStyleConfig {
    /// A category or an app has a style of its own that polishes.
    public var polishesSomewhere: Bool { apps.values.contains(where: \.polishes) || categories.values.contains(where: \.polishes) }
}
