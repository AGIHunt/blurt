// A rich text box in Safari (WebKit: the WeChat Official Accounts editor, Mail) has two ways to say where something is. Positions, which it counts
// from the top of the whole page when asked to select, from the box when it says what is selected, and past pictures and empty paragraphs in neither
// as the text it reads: asked for 已经输入 it selects words of another paragraph, and says it has 已经输入 (measured 2026-12-10). And markers,
// which are right. The text between two markers is the box's text with an object sign for each picture, the bullets
// and numbers of lists, and some more line breaks. This is that
// text beside the one the box reads, so that a place in one is known in the other.
import Foundation

public struct MarkedText: Equatable {
    /// the characters both have: where each is in the text, and where between the markers
    private let inText: [Int], inMarked: [Int]
    private let text: [UInt16], marked: [UInt16]

    /// nil when the two differ by more than breaks, spaces, pictures and the signs of a list: then nothing is known.
    public init?(text: String, marked: String) {
        let t = Array(text.utf16), m = Array(marked.utf16)
        var a: [Int] = [], b: [Int] = [], i = 0, j = 0
        /// the stretch `s` of the marked text, from here on in the text
        func match(_ s: Range<Int>) -> Bool {
            var x: [Int] = [], y: [Int] = [], k = i
            for n in s {
                while k < t.count, !MarkedText.same(t[k], m[n]), MarkedText.extra(t[k]) || MarkedText.space(t[k]) { k += 1 }
                guard k < t.count, MarkedText.same(t[k], m[n]) else {
                    if MarkedText.space(m[n]) { continue }
                    return false
                }
                x.append(k); y.append(n)
                k += 1
            }
            a += x; b += y; i = k
            return true
        }
        while j < m.count {
            if MarkedText.extra(m[j]) { j += 1; continue }
            let end = m[j...].firstIndex(where: MarkedText.extra) ?? m.count
            if !match(j..<end) {
                // "• " or "12. " before a list's line, which the box doesn't read
                guard let gap = m[j..<min(end, j + 8)].firstIndex(where: MarkedText.space), match(gap + 1..<end) else { return nil }
            }
            j = end
        }
        while i < t.count { guard MarkedText.extra(t[i]) || MarkedText.space(t[i]) else { return nil }; i += 1 }
        inText = a; inMarked = b; self.text = t; self.marked = m
    }

    private static func line(_ u: UInt16) -> Bool { u == 0x0A || u == 0x0D || u == 0x2028 || u == 0x2029 }
    private static func extra(_ u: UInt16) -> Bool { line(u) || u == 0xFFFC }
    private static func space(_ u: UInt16) -> Bool { u == 0x20 || u == 0xA0 }
    private static func same(_ a: UInt16, _ b: UInt16) -> Bool { a == b || (space(a) && space(b)) }

    /// The end of the first character both have, in the marked text.
    public var firstCharacter: Int? {
        inMarked.first.map { UTF16.isLeadSurrogate(marked[$0]) ? $0 + 2 : $0 + 1 }
    }

    /// A range of the text, as how far into the marked text it starts and ends. Words start before their first character and end after their last,
    /// so the end of a paragraph is never the start of the next.
    public func span(_ r: NSRange) -> (from: Int, to: Int)? {
        guard r.location >= 0, NSMaxRange(r) <= text.count else { return nil }
        guard r.length > 0 else { return place(r.location).map { ($0, $0) } }
        let a = MarkedText.line(text[r.location]) ? place(r.location) : before(r.location)
        let e = NSMaxRange(r), b = MarkedText.line(text[e - 1]) ? place(e) : after(e)
        guard let from = a, let to = b, from <= to else { return nil }
        return (from, to)
    }

    /// `p` is the same start of a line as `want`: nothing but a list's number or a picture lies between, and the line before has ended.
    public func starts(_ p: Int, as want: Int) -> Bool {
        if p == want { return true }
        guard p >= 0, p < want, want <= marked.count else { return false }
        let i = first(inMarked, p), end = i > 0 ? inMarked[i - 1] + 1 : 0
        return (i == inMarked.count || inMarked[i] >= want) && (p == 0 || marked[end..<p].contains(where: MarkedText.line))
    }

    /// How far into the marked text the selection starts and ends → in the text.
    public func range(from: Int, to: Int) -> NSRange {
        let a = from < to ? first(inMarked, from) : inMarked.count
        guard from < to, a < inMarked.count, inMarked[a] < to else { return NSRange(location: cursor(from), length: 0) }
        let b = first(inMarked, to)
        return NSRange(location: inText[a], length: inText[b - 1] + 1 - inText[a])
    }

    private func before(_ p: Int) -> Int? {
        let i = first(inText, p)
        return i < inText.count ? inMarked[i] : nil
    }

    private func after(_ p: Int) -> Int? {
        let i = first(inText, p)
        return i > 0 ? inMarked[i - 1] + 1 : nil
    }

    /// The cursor: behind the character before it; at the start of a paragraph, before the one after it; in an empty one, as many breaks on.
    private func place(_ p: Int) -> Int? {
        if p > 0, !MarkedText.line(text[p - 1]) { return after(p) }
        if p < text.count, !MarkedText.line(text[p]) { return before(p) }
        let i = first(inText, p)
        var breaks = p - (i > 0 ? inText[i - 1] + 1 : 0), m = i > 0 ? inMarked[i - 1] + 1 : 0
        while breaks > 0, m < marked.count, MarkedText.extra(marked[m]) { if MarkedText.line(marked[m]) { breaks -= 1 }; m += 1 }
        return m
    }

    private func cursor(_ m: Int) -> Int {
        let i = first(inMarked, m), start = i > 0 ? inMarked[i - 1] + 1 : 0, end = i < inText.count ? inText[i] : text.count
        // right before a character that starts a paragraph: there, however many breaks and pictures lie between
        if i < inMarked.count, inMarked[i] == m, m > start { return end }
        let breaks = marked[min(start, marked.count)..<min(max(start, m), marked.count)].filter(MarkedText.line).count
        return min(end, (i > 0 ? inText[i - 1] + 1 : 0) + breaks)
    }

    private func first(_ a: [Int], _ p: Int) -> Int {
        var lo = 0, hi = a.count
        while lo < hi { let m = (lo + hi) / 2; if a[m] < p { lo = m + 1 } else { hi = m } }
        return lo
    }
}
