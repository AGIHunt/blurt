// A fixture the Mac shares with the desktop app (tests/fixtures/*.json: Rust in apps/desktop/src-tauri, TypeScript in
// web/apps/desktop), so a rule both have is tested with the same cases.
import Foundation

enum SharedCases {
    static func load(_ name: String) throws -> [String: Any] {
        var u = URL(fileURLWithPath: #filePath)
        for _ in 0..<7 { u.deleteLastPathComponent() }
        let d = try Data(contentsOf: u.appendingPathComponent("tests/fixtures/\(name).json"))
        return try JSONSerialization.jsonObject(with: d) as! [String: Any]
    }

    static func rows(_ name: String, _ key: String) throws -> [[String: Any]] { try load(name)[key] as! [[String: Any]] }
}
