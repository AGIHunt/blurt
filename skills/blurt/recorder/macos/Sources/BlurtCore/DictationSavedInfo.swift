// Saved info (常用信息; docs/design/dictation.md §Saved info): an address, a mailbox, a phone number the user keeps under
// a name, typed when they say the name ("发到我的 126 邮箱"). $BLURT_HOME/dictation/saved.json, readable by the user
// only. The speech and polish models are told the names, never what is kept under them: the content goes in on this Mac,
// after the text is finished, and what is sent to a cloud service has it taken out again (`mask`). Whether a sentence
// wants the content or only talks about the thing ("我的 126 邮箱收不到信") is the model's call (polish.py `saved`).
// Pure but for the file; DictationSavedInfoTests.
import Foundation

public struct SavedInfo: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var text: String
    public init(id: String = UUID().uuidString.lowercased(), name: String, text: String) { self.id = id; self.name = name; self.text = text }

    init?(json o: [String: Any]) {
        guard let n = o["name"] as? String, let t = o["text"] as? String, !n.isEmpty, !t.isEmpty else { return nil }
        self.init(id: o["id"] as? String ?? UUID().uuidString.lowercased(), name: n, text: t)
    }
    var json: [String: Any] { ["id": id, "name": name, "text": text] }
}

public enum DictationSavedInfo {
    /// A name found in a finished text: where (with a "我的" / "my" in front of it, which goes with it), and the words
    /// around it for the model to judge.
    public struct Hit: Equatable, Sendable {
        public var info: SavedInfo
        public var range: Range<String.Index>
        public var before: String
        public var said: String
        public var after: String
    }

    static let around = 120

    /// Letters and digits only, in one case and width: "126邮箱" is "126 邮箱".
    static func key(_ c: Character) -> Character? {
        let s = String(c).folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
        guard let f = s.first, f.isLetter || f.isNumber else { return nil }
        return f
    }

    /// The names in `text`, in order; the longest one where two overlap. A name in Latin letters or digits only counts as
    /// a whole word ("home" isn't in "homepage").
    public static func hits(in text: String, _ items: [SavedInfo]) -> [Hit] {
        let chars = text.indices.compactMap { i in key(text[i]).map { (i, $0) } }
        var taken = [Bool](repeating: false, count: chars.count)
        var out: [Hit] = []
        for item in items.sorted(by: { $0.name.count > $1.name.count }) {
            let name = item.name.compactMap(key)
            guard !name.isEmpty, chars.count >= name.count else { continue }
            for a in 0...(chars.count - name.count) {
                let b = a + name.count
                guard (a..<b).allSatisfy({ !taken[$0] && chars[$0].1 == name[$0 - a] }) else { continue }
                var from = chars[a].0
                let to = text.index(after: chars[b - 1].0)
                guard wholeWord(text, from, to) else { continue }
                for i in a..<b { taken[i] = true }
                let said = String(text[from..<to])
                let before = String(text[..<from].suffix(around)), after = String(text[to...].prefix(around))
                for mine in ["我的", "my ", "My "] where text[..<from].trimmedEnd.hasSuffix(mine.trimmingCharacters(in: .whitespaces)) {
                    let head = text[..<from].trimmedEnd
                    let start = head.index(head.endIndex, offsetBy: -mine.trimmingCharacters(in: .whitespaces).count)
                    if mine == "我的" || wholeWord(text, start, head.endIndex) { from = start }
                    break
                }
                out.append(Hit(info: item, range: from..<to, before: before, said: said, after: after))
            }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func wholeWord(_ t: String, _ a: String.Index, _ b: String.Index) -> Bool {
        func latin(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
        if a > t.startIndex, latin(t[a]), latin(t[t.index(before: a)]) { return false }
        if b < t.endIndex, latin(t[b]), latin(t[t.index(before: b)]) { return false }
        return true
    }

    /// The whole take is a name and nothing else: what is kept under it is what was asked for — no model needed.
    public static func alone(_ text: String, _ hits: [Hit]) -> Bool {
        guard hits.count == 1, let h = hits.first else { return false }
        return !(String(text[..<h.range.lowerBound]) + String(text[h.range.upperBound...])).contains { key($0) != nil }
    }

    /// The text with the content in place of the hits `fill` says yes to.
    public static func filled(_ text: String, _ hits: [Hit], fill: [Bool]) -> String {
        guard hits.count == fill.count, fill.contains(true) else { return text }
        if alone(text, hits) { return hits[0].info.text }
        var out = "", at = text.startIndex
        for (h, yes) in zip(hits, fill) where yes {
            let before = text[at..<h.range.lowerBound]
            out += before
            if let a = out.last, let b = h.info.text.first, gap(a, b) { out += " " }
            out += h.info.text
            at = h.range.upperBound
            if at < text.endIndex, let a = h.info.text.last, gap(a, text[at]) { out += " " }
        }
        return out + text[at...]
    }

    /// Chinese next to a letter or a digit: a space, as the rest of the text has it.
    private static func gap(_ a: Character, _ b: Character) -> Bool {
        func cjk(_ c: Character) -> Bool { DictationStyleVariant.isCJK(c) }
        func latin(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
        return cjk(a) && latin(b) || latin(a) && cjk(b)
    }

    /// What is kept, taken out of a text that goes to a cloud service (the field around the cursor, the last dictations):
    /// its name instead. Short content (under 4 characters) would hit by chance and is left alone.
    public static func mask(_ text: String, _ items: [SavedInfo]) -> String {
        items.filter { $0.text.count >= 4 }.sorted { $0.text.count > $1.text.count }
            .reduce(text) { $0.replacingOccurrences(of: $1.text, with: $1.name) }
    }
}

private extension Substring {
    var trimmedEnd: Substring {
        var s = self
        while let c = s.last, c == " " || c == "\u{3000}" { s.removeLast() }
        return s
    }
}

/// The file. Written whole and atomically, 0600; a file that can't be read is never overwritten by an edit.
public final class DictationSavedInfoStore {
    public static let shared = DictationSavedInfoStore()
    public static let changed = Notification.Name("dev.blurt.dictation.saved.changed")
    private let lock = NSLock()
    private var cache: (stamp: Date?, items: [SavedInfo])?
    public var url: URL { DictationHistory.dir.appendingPathComponent("saved.json") }

    public init() {}

    public func load() -> [SavedInfo] { lock.lock(); defer { lock.unlock() }; return read() ?? [] }

    private func read() -> [SavedInfo]? {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let c = cache, c.stamp == stamp { return c.items }
        guard FileManager.default.fileExists(atPath: url.path) else { cache = (nil, []); return [] }
        guard let d = try? Data(contentsOf: url), let a = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return nil }
        let items = a.compactMap(SavedInfo.init(json:))
        cache = (stamp, items)
        return items
    }

    /// nil: stored. Else why not.
    public enum Refusal: Equatable { case nameTaken, empty, unreadable }

    /// Adds the item, or replaces the one with its id (an edit, an Undo); `at`: where it was.
    @discardableResult
    public func put(_ i: SavedInfo, at: Int? = nil) -> Refusal? {
        var v = i
        v.name = i.name.trimmingCharacters(in: .whitespacesAndNewlines)
        v.text = i.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard v.name.contains(where: { DictationSavedInfo.key($0) != nil }), !v.text.isEmpty else { return .empty }
        return edit { items in
            let k = v.name.compactMap(DictationSavedInfo.key)
            if items.contains(where: { $0.id != v.id && $0.name.compactMap(DictationSavedInfo.key) == k }) { return .nameTaken }
            if let n = items.firstIndex(where: { $0.id == v.id }) { items[n] = v }
            else { items.insert(v, at: min(max(0, at ?? items.count), items.count)) }
            return nil
        }
    }

    /// Where it was, for Undo (nil: not there).
    @discardableResult
    public func remove(_ id: String) -> Int? {
        var was: Int?
        _ = edit { items in
            was = items.firstIndex { $0.id == id }
            if let n = was { items.remove(at: n) }
            return nil
        }
        return was
    }

    private func edit(_ f: (inout [SavedInfo]) -> Refusal?) -> Refusal? {
        lock.lock()
        guard var items = read() else { lock.unlock(); return .unreadable }
        if let r = f(&items) { lock.unlock(); return r }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = url.appendingPathExtension("tmp")
        guard let d = try? JSONSerialization.data(withJSONObject: items.map(\.json), options: [.prettyPrinted, .sortedKeys]),
              fm.createFile(atPath: tmp.path, contents: d, attributes: [.posixPermissions: 0o600]),
              rename(tmp.path, url.path) == 0 else { lock.unlock(); return .unreadable }
        cache = nil
        lock.unlock()
        DispatchQueue.main.async { NotificationCenter.default.post(name: DictationSavedInfoStore.changed, object: nil) }
        return nil
    }
}
