import XCTest
@testable import BlurtCore

final class DictationWordListTests: XCTestCase {
    func testAListGoesInAtOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("words-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let v = DictationVocabulary(url: dir.appendingPathComponent("vocabulary.json"))
        v.add("tmux")
        v.add("豆包", source: .learned)
        v.remove("豆包")             // remembered as rejected
        XCTAssertEqual(v.add([("TMUX", []), ("豆包", ["豆宝"]), ("Claude Code", ["cloud code", "Claude Code"]), (" ", []), ("claude code", ["clock code"])]),
                       ["豆包", "Claude Code"])
        let all = v.load().filter { $0.state == .active }
        XCTAssertEqual(all.map(\.term), ["tmux", "豆包", "Claude Code"])
        XCTAssertEqual(all.last?.soundsLike, ["cloud code", "clock code"])
        XCTAssertEqual(v.add([("tmux", [])]), [])
    }

    func testTheFile() {
        XCTAssertEqual(DictationVocabulary.csv([VocabTerm(term: "豆包"), VocabTerm(term: "Smith, Lee \"& Co\"")]), "豆包\n\"Smith, Lee \"\"& Co\"\"\"\n")
    }
}
