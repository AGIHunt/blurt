import XCTest
@testable import BlurtCore

final class DictationSavedInfoTests: XCTestCase {
    let mail = SavedInfo(id: "m", name: "126 邮箱", text: "someone@126.com")
    let office = SavedInfo(id: "o", name: "公司地址", text: "上海市示例路 1 号 5 楼")
    let home = SavedInfo(id: "h", name: "home", text: "12 Example St")

    /// tests/fixtures/dictation_saved.json: the desktop app's too
    func testTheSharedCases() throws {
        let all = try SharedCases.rows("dictation_saved", "items").map { SavedInfo(id: $0["id"] as! String, name: $0["name"] as! String, text: $0["text"] as! String) }
        func items(_ c: [String: Any]) -> [SavedInfo] { (c["items"] as! [String]).map { id in all.first { $0.id == id }! } }
        for c in try SharedCases.rows("dictation_saved", "cases") {
            let t = c["text"] as! String, h = DictationSavedInfo.hits(in: t, items(c))
            XCTAssertEqual(h.map(\.info.id), c["hits"] as? [String], t)
            if let a = c["alone"] as? Bool { XCTAssertEqual(DictationSavedInfo.alone(t, h), a, t) }
            XCTAssertEqual(DictationSavedInfo.filled(t, h, fill: h.map { _ in c["fill"] as? Bool ?? false }), c["want"] as? String)
        }
        for c in try SharedCases.rows("dictation_saved", "mask") {
            XCTAssertEqual(DictationSavedInfo.mask(c["text"] as! String, items(c)), c["want"] as? String)
        }
    }

    func testTheStore() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("saved-\(UUID().uuidString)")
        setenv("BLURT_HOME", dir.path, 1)
        defer { unsetenv("BLURT_HOME"); try? FileManager.default.removeItem(at: dir) }
        let s = DictationSavedInfoStore()
        guard s.url.path.hasPrefix(dir.path) else { throw XCTSkip("BLURT_HOME is read once") }
        XCTAssertNil(s.put(mail)); XCTAssertNil(s.put(office))
        XCTAssertEqual(s.put(SavedInfo(name: "126邮箱", text: "x")), .nameTaken)
        XCTAssertEqual(s.put(SavedInfo(name: " ", text: "x")), .empty)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: s.url.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(s.remove("m"), 0)
        XCTAssertNil(s.put(mail, at: 0))
        XCTAssertEqual(DictationSavedInfoStore().load(), [mail, office])
        // a file that can't be read isn't written over
        try Data("not json".utf8).write(to: s.url)
        XCTAssertEqual(DictationSavedInfoStore().put(home), .unreadable)
        XCTAssertEqual(try String(contentsOf: s.url, encoding: .utf8), "not json")
    }
}
