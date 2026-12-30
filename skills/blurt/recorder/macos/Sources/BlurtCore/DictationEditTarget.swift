// Voice edit (docs/design/voice-edit.md): which text a spoken instruction is about, and what stays true of it once the answer is written.
// Positions are UTF-16, as Accessibility and the answer of polish.py's `edit` count them.
import Foundation

public enum DictationEditTarget {
    /// what is sent of the text before the cursor, and of a selection (voice_edit.py TARGET_MAX)
    public static let beforeMax = 2000
    public static let selectionMax = 6000
    static let contextMax = 300
    /// a terminal's last dictation is taken back with ⌫, one press a character: no longer than this, and on one line (a paste over several
    /// lines is one "[Pasted text]" block in Claude Code and Codex)
    public static let typedMax = 400

    public enum Kind: String { case selection, beforeCursor, lastInsertion }

    public struct Target: Equatable {
        public var kind: Kind
        /// where it is in the field (a target from the clipboard or a terminal starts at 0)
        public var range: NSRange
        public var text: String
        public var before = "", after = ""
        /// the last dictation, when the target ends with it and is more than it
        public var justSaid = ""
        public init(kind: Kind, range: NSRange, text: String, before: String = "", after: String = "", justSaid: String = "") {
            self.kind = kind; self.range = range; self.text = text; self.before = before; self.after = after; self.justSaid = justSaid
        }
    }

    public enum Found: Equatable { case target(Target), blank, tooLong }

    /// The selection, else the text before the cursor; with the cursor inside a line, not right after the last dictation, the rest of that line too.
    public static func find(in text: String, selection: NSRange, lastTyped: String?) -> Found {
        let ns = text as NSString
        let lo = min(max(0, selection.location), ns.length), hi = min(ns.length, lo + max(0, selection.length))
        if hi > lo {
            let r = NSRange(location: lo, length: hi - lo), t = ns.substring(with: r)
            if blank(t) { return .blank }
            if r.length > selectionMax { return .tooLong }
            return .target(Target(kind: .selection, range: r, text: t, before: head(ns, lo), after: tail(ns, hi)))
        }
        let said = lastTyped.flatMap { blank($0) ? nil : $0 }
        let resting = said.map { ns.substring(to: lo).hasSuffix($0) } ?? false
        var end = lo
        if !resting {
            let nl = ns.rangeOfCharacter(from: .newlines, range: NSRange(location: lo, length: ns.length - lo))
            let line = nl.location == NSNotFound ? ns.length : nl.location
            if line - lo <= beforeMax { end = line }
        }
        let start = boundary(ns, max(0, lo - beforeMax))
        let r = NSRange(location: start, length: end - start), t = ns.substring(with: r)
        if blank(t) { return .blank }
        return .target(Target(kind: .beforeCursor, range: r, text: t, before: head(ns, start), after: tail(ns, end),
                              justSaid: resting && said != t ? said ?? "" : ""))
    }

    /// The last dictation after an edit of a target that ended with it: what it reads now; nil once the change reached outside it.
    public static func justSaid(after t: Target, start: Int, result: String) -> String? {
        let said = t.kind == .lastInsertion ? t.text : t.justSaid
        guard !said.isEmpty else { return nil }
        let from = (t.text as NSString).length - (said as NSString).length
        guard from >= 0, start >= from, (result as NSString).length > from else { return nil }
        return (result as NSString).substring(from: from)
    }

    /// Taking `text` back by ⌫ is safe: one line, not long, and every character one press whoever counts them (an emoji made of several isn't).
    public static func canRetype(_ text: String) -> Bool {
        !text.isEmpty && text.count <= typedMax && !text.contains(where: \.isNewline) && text.allSatisfy { $0.unicodeScalars.count == 1 }
    }

    /// A terminal's screen shows `text`, however the terminal, or the box a program draws there, broke it over lines.
    public static func shows(_ screen: String, _ text: String) -> Bool {
        func bare(_ s: String) -> String {
            String(String.UnicodeScalarView(s.unicodeScalars.filter {
                !$0.properties.isWhitespace && !(0x2500...0x259F).contains($0.value) && $0 != "|"
            }))
        }
        let t = bare(text)
        return !t.isEmpty && bare(screen).contains(t)
    }

    /// Every kind of line break as \n, at the same length: what the model is shown (a lone \r, Word's; U+2028), so an offset in one is one in the other.
    public static func plainBreaks(_ s: String) -> String {
        String(utf16CodeUnits: s.utf16.map { u in u == 0x2028 || u == 0x2029 || u == 0x0B ? 0x0A : u }, count: s.utf16.count)
            .replacingOccurrences(of: "\r\n", with: "\u{1}\n", options: .literal)
            .replacingOccurrences(of: "\r", with: "\n", options: .literal)
            .replacingOccurrences(of: "\u{1}\n", with: "\r\n", options: .literal)
    }

    /// The same words, however each side tells its line breaks.
    public static func sameWords(_ a: String, _ b: String) -> Bool {
        func line(_ s: String) -> [Unicode.Scalar] {
            s.unicodeScalars.filter { !CharacterSet.newlines.contains($0) }.map { $0 == "\u{A0}" ? " " : $0 }
        }
        return a == b || (!blank(a) && line(a) == line(b))
    }

    /// From the cursor to the end of `r`, then back over it: how many arrow presses each (to the right above 0). nil: too far to walk.
    public static func arrows(in text: String, cursor: Int, to r: NSRange, most: Int = 400) -> (move: Int, select: Int)? {
        let ns = text as NSString, c = min(max(0, cursor), ns.length), e = NSMaxRange(r)
        guard e <= ns.length else { return nil }
        let move = ns.substring(with: NSRange(location: min(c, e), length: abs(c - e))).count, select = ns.substring(with: r).count
        return move + select > most ? nil : (c > e ? -move : move, select)
    }

    public static func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// never between the halves of a character
    private static func boundary(_ ns: NSString, _ i: Int) -> Int {
        i <= 0 || i >= ns.length ? min(max(0, i), ns.length) : ns.rangeOfComposedCharacterSequence(at: i).location
    }
    private static func head(_ ns: NSString, _ i: Int) -> String {
        let a = boundary(ns, max(0, i - contextMax))
        return ns.substring(with: NSRange(location: a, length: i - a))
    }
    private static func tail(_ ns: NSString, _ i: Int) -> String {
        let b = boundary(ns, min(ns.length, i + contextMax))
        return ns.substring(with: NSRange(location: i, length: max(0, b - i)))
    }
}
