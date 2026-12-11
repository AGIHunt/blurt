import XCTest
@testable import BlurtCore

final class DictationSavedInfoTests: XCTestCase {
    let mail = SavedInfo(id: "m", name: "126 邮箱", text: "someone@126.com")
    let office = SavedInfo(id: "o", name: "公司地址", text: "上海市示例路 1 号 5 楼")
    let home = SavedInfo(id: "h", name: "home", text: "12 Example St")

    private func fill(_ t: String, _ yes: Bool = true) -> String {
        let h = DictationSavedInfo.hits(in: t, [mail, office, home])
        return DictationSavedInfo.filled(t, h, fill: h.map { _ in yes })
    }

    func testTheContentGoesInForTheName() {
        XCTAssertEqual(fill("你把文件发到我的126邮箱吧。"), "你把文件发到 someone@126.com 吧。")
        XCTAssertEqual(fill("发到 126 邮箱，发票寄公司地址。"), "发到 someone@126.com，发票寄上海市示例路 1 号 5 楼。")
        XCTAssertEqual(fill("Ship it to my home, please."), "Ship it to 12 Example St, please.")
        XCTAssertEqual(fill("我的 126 邮箱收不到信", false), "我的 126 邮箱收不到信")
    }

    func testANameAloneIsItsContent() {
        let h = DictationSavedInfo.hits(in: "126邮箱。", [mail])
        XCTAssertTrue(DictationSavedInfo.alone("126邮箱。", h))
        XCTAssertEqual(fill("126邮箱。"), "someone@126.com")
        XCTAssertEqual(fill("我的公司地址"), office.text)
        XCTAssertFalse(DictationSavedInfo.alone("发到126邮箱", DictationSavedInfo.hits(in: "发到126邮箱", [mail])))
    }

    func testOnlyWholeNames() {
        XCTAssertTrue(DictationSavedInfo.hits(in: "The homepage is slow", [home]).isEmpty)
        XCTAssertTrue(DictationSavedInfo.hits(in: "1126 邮箱", [mail]).isEmpty)
        // the longest name wins where two overlap
        let two = [SavedInfo(id: "a", name: "邮箱", text: "a@b.co"), mail]
        XCTAssertEqual(DictationSavedInfo.hits(in: "发到126邮箱和邮箱", two).map(\.info.id), ["m", "a"])
        XCTAssertEqual(DictationSavedInfo.hits(in: "", [mail]).count, 0)
    }

    func testTheContentNeverGoesToAService() {
        XCTAssertEqual(DictationSavedInfo.mask("请寄到上海市示例路 1 号 5 楼，或发 someone@126.com", [mail, office]), "请寄到公司地址，或发 126 邮箱")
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
