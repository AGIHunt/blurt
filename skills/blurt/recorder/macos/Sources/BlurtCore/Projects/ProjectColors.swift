// Which of the palette's colours each project has (BlurtApp ProjectLook): its id's own (a hash, the same on every launch
// and every computer), unless a project with an earlier id has that one — then the next free colour. With more projects
// than colours the rest share, each its own hash's. By id, never by the sidebar's order: dragging a project there or
// using one doesn't repaint anything.
import Foundation

public enum ProjectColors {
    public static func hashed(_ id: String, of count: Int) -> Int {
        var h: UInt32 = 2166136261                       // FNV-1a: stable across launches, unlike hashValue
        for b in id.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Int(h % UInt32(max(1, count)))
    }

    public static func assign(_ ids: [String], of count: Int) -> [String: Int] {
        var taken = Set<Int>(), out: [String: Int] = [:]
        for id in Set(ids).sorted() {
            let own = hashed(id, of: count)
            let free = (0..<count).map { (own + $0) % count }.first { !taken.contains($0) } ?? own
            taken.insert(free)
            out[id] = free
        }
        return out
    }
}
