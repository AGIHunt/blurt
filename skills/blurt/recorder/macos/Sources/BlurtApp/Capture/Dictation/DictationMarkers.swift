// A rich text box in Safari and other WebKit apps, by its text markers: positions there select other words than the ones asked for and say they
// didn't (BlurtCore MarkedText). Read-only but for `select`, which moves the selection as a click would.
import AppKit
import ApplicationServices
import BlurtCore

struct DictationMarkers {
    private let el: AXUIElement
    private let start: AXTextMarker
    /// nil: what the box reads and what its markers say can't be told to be the same. No place in it is known then.
    private let text: MarkedText?
    private let words: NSString

    /// nil: not such a box. A plain text box of WebKit's isn't (its positions are right, its markers have no place in it).
    init?(_ el: AXUIElement, text: String) {
        guard DictationMarkers.isWebKit(el), let all = DictationMarkers.ask(el, "AXTextMarkerRangeForUIElement", el), CFGetTypeID(all) == AXTextMarkerRangeGetTypeID() else { return nil }
        let start = AXTextMarkerRangeCopyStartMarker(all as! AXTextMarkerRange)   // swiftlint:disable:this force_cast
        guard let marked = DictationMarkers.ask(el, "AXStringForTextMarkerRange", all) as? String else { return nil }
        self.el = el; self.start = start; words = marked as NSString
        self.text = MarkedText(text: text, marked: marked)
        if let t = self.text, t.firstCharacter.flatMap(marker) == nil { return nil }
    }

    /// Chromium has markers too, but none by number, and positions that are right (FieldPositions).
    private static func isWebKit(_ el: AXUIElement) -> Bool {
        var names: CFArray?
        return AXUIElementCopyParameterizedAttributeNames(el, &names) == .success && (names as? [String])?.contains("AXTextMarkerForIndex") == true
    }

    /// Where the caret is on the screen (Accessibility coordinates), in any box of WebKit's.
    static func caret(_ el: AXUIElement) -> CGRect? {
        var v: CFTypeRef?
        guard isWebKit(el), AXUIElementCopyAttributeValue(el, "AXSelectedTextMarkerRange" as CFString, &v) == .success, let s = v,
              let b = ask(el, "AXBoundsForTextMarkerRange", s), CFGetTypeID(b) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        return AXValueGetValue(b as! AXValue, .cgRect, &r) && r.height > 0 ? r : nil   // swiftlint:disable:this force_cast
    }

    /// What is selected, in the text. nil: somewhere else on the page, or not known.
    func selection() -> NSRange? {
        guard let t = text, let s = span() else { return nil }
        return t.range(from: s.from, to: s.to)
    }

    /// `range` of the text is what is selected, and the words are the ones there.
    func has(_ range: NSRange) -> Bool {
        guard let t = text, let want = t.span(range), let s = span() else { return false }
        let from = t.starts(s.from, as: want.from) || (want.from < want.to && selected().flatMap(string) == part(want.from, want.to))
        return from && (s.to == want.to || (range.length == 0 && s.from == s.to))
    }

    func select(_ range: NSRange) -> Bool {
        guard let want = text?.span(range), let a = marker(want.from), let b = want.to == want.from ? a : marker(want.to) else { return false }
        return AXUIElementSetAttributeValue(el, "AXSelectedTextMarkerRange" as CFString, AXTextMarkerRangeCreate(nil, a, b)) == .success
    }

    private func selected() -> AXTextMarkerRange? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, "AXSelectedTextMarkerRange" as CFString, &v) == .success, let s = v,
              CFGetTypeID(s) == AXTextMarkerRangeGetTypeID() else { return nil }
        return (s as! AXTextMarkerRange)   // swiftlint:disable:this force_cast
    }

    private func span() -> (from: Int, to: Int)? {
        guard let s = selected(), let a = into(AXTextMarkerRangeCopyStartMarker(s)), let b = into(AXTextMarkerRangeCopyEndMarker(s)), a <= b else { return nil }
        return (a, b)
    }

    /// How far into the box's text a marker is; nil: before it.
    private func into(_ m: AXTextMarker) -> Int? {
        if CFEqual(m, start) { return 0 }
        guard let r = DictationMarkers.ask(el, "AXTextMarkerRangeForUnorderedTextMarkers", [start, m] as CFArray), CFGetTypeID(r) == AXTextMarkerRangeGetTypeID(),
              CFEqual(AXTextMarkerRangeCopyStartMarker(r as! AXTextMarkerRange), start) else { return nil }   // swiftlint:disable:this force_cast
        return (DictationMarkers.ask(el, "AXStringForTextMarkerRange", r) as? String)?.utf16.count
    }

    /// The marker `n` characters into the box. The page numbers its markers in order, from its own top: halved until it is found (0.1 ms each).
    private func marker(_ n: Int) -> AXTextMarker? {
        func at(_ i: Int) -> AXTextMarker? {
            guard let m = DictationMarkers.ask(el, "AXTextMarkerForIndex", i as CFNumber), CFGetTypeID(m) == AXTextMarkerGetTypeID() else { return nil }
            return (m as! AXTextMarker)   // swiftlint:disable:this force_cast
        }
        var lo = 0, hi = max(64, words.length)
        while hi < 1 << 24, let m = at(hi), (into(m) ?? -1) < n { lo = hi; hi *= 2 }
        while lo < hi {
            let mid = (lo + hi) / 2
            if let m = at(mid), (into(m) ?? -1) < n { lo = mid + 1 } else { hi = mid }
        }
        if let m = at(lo), into(m) == n { return m }
        if n == 0 { return start }
        // before the first word of a list's line: the page has that place before its number, and none between. Of a table's cell: the tab before it
        // is counted only once a character of the cell is in, so it is the words from there on that tell it from the end of the cell before
        guard lo > 0, let m = at(lo - 1), let k = into(m), let next = at(lo), let e = into(next), e > n,
              text?.starts(k, as: n) == true || string(AXTextMarkerRangeCreate(nil, m, next)) == part(n, e) else { return nil }
        return m
    }

    private func string(_ r: AXTextMarkerRange) -> String? { DictationMarkers.ask(el, "AXStringForTextMarkerRange", r) as? String }

    private func part(_ a: Int, _ b: Int) -> String { words.substring(with: NSRange(location: a, length: min(b, words.length) - a)) }

    private static func ask(_ el: AXUIElement, _ name: String, _ about: CFTypeRef) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(el, name as CFString, about, &v) == .success ? v : nil
    }
}
