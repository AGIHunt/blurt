// A web page's text box (Claude, Lark, Notion: Chromium) reads with a line break between its paragraphs, and leaves those breaks out when it
// counts positions. Past the first paragraph every position is off by the paragraphs before it: asked for 三点 it selects 点开, and says it did as
// asked (measured 2026-12-10). The box can also be asked what it has at a position; that text, set beside the one it reads, gives each its place.
import Foundation

public struct FieldPositions: Equatable {
    /// for each unit (UTF-16) the box counts, where it is in the text it reads
    let map: [Int]
    let length: Int

    /// `own`: the text by the box's own count. nil when it isn't `text` with line breaks (or spaces) left out: then nothing is known of its positions.
    public init?(text: String, own: String) {
        let t = Array(text.utf16), o = Array(own.utf16)
        var map: [Int] = [], i = 0
        map.reserveCapacity(o.count)
        for u in o {
            while i < t.count, t[i] != u, FieldPositions.gap(t[i]) { i += 1 }
            guard i < t.count, t[i] == u else { return nil }
            map.append(i)
            i += 1
        }
        while i < t.count { guard FieldPositions.gap(t[i]) else { return nil }; i += 1 }
        self.map = map
        length = t.count
    }

    private static func gap(_ u: UInt16) -> Bool { u == 0x0A || u == 0x0D || u == 0x20 || u == 0x2028 || u == 0x2029 || u == 0xA0 }

    /// A place in the text, as the box counts it.
    public func inField(_ r: NSRange) -> NSRange {
        let a = first(atOrAfter: r.location), b = first(atOrAfter: NSMaxRange(r))
        return NSRange(location: a, length: max(0, b - a))
    }

    /// `p` is the end of a paragraph the box counts no break after: to the box that is also where the next one starts, and there it goes.
    public func endsParagraph(_ p: Int) -> Bool {
        let i = first(atOrAfter: p)
        return i > 0 && i < map.count && map[i] > p && map[i - 1] == p - 1
    }

    /// A place the box names, in the text it reads.
    public func inText(_ r: NSRange) -> NSRange {
        let a = min(max(0, r.location), map.count), b = min(map.count, a + max(0, r.length))
        guard b > a else { return NSRange(location: a == map.count ? length : a == 0 ? 0 : map[a - 1] + 1, length: 0) }
        return NSRange(location: map[a], length: map[b - 1] + 1 - map[a])
    }

    private func first(atOrAfter p: Int) -> Int {
        var lo = 0, hi = map.count
        while lo < hi { let m = (lo + hi) / 2; if map[m] < p { lo = m + 1 } else { hi = m } }
        return lo
    }
}
