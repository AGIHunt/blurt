import BlurtRemoteKit
import XCTest

/// A password typed on a phone's keyboard reaches a locked Mac as key presses (RemoteChord.strokes, 2026-12-08).
final class RemoteStrokesTests: XCTestCase {
    func testLettersDigitsAndShiftedSymbols() {
        XCTAssertEqual(RemoteChord.strokes("aB3!"), [RemoteChord([], "A"), RemoteChord(.shift, "B"), RemoteChord([], "3"), RemoteChord(.shift, "1")])
        XCTAssertEqual(RemoteChord.strokes("a b"), [RemoteChord([], "A"), RemoteChord([], "Space"), RemoteChord([], "B")])
        XCTAssertEqual(RemoteChord.strokes("_+{}:\"<>?|~"), ["-", "=", "[", "]", ";", "'", ",", ".", "/", "\\", "`"].map { RemoteChord(.shift, $0) })
        XCTAssertEqual(RemoteChord.strokes("-=[];',./\\`"), ["-", "=", "[", "]", ";", "'", ",", ".", "/", "\\", "`"].map { RemoteChord([], $0) })
    }

    func testEveryStrokeIsAKeyThatTypes() {
        let all = (32...126).map { String(UnicodeScalar(UInt8($0))) }.joined()
        let keys = RemoteChord.strokes(all)
        XCTAssertEqual(keys?.count, all.count)
        for c in keys ?? [] {
            XCTAssertNotNil(RemoteKey.named(c.key), c.key)
            XCTAssertTrue(c.types, c.key)
        }
    }

    /// What isn't a password stays text, and is refused at the lock screen as before: a take, Chinese, a line break, too long, nothing.
    func testNotAPassword() {
        XCTAssertNil(RemoteChord.strokes("你好"))
        XCTAssertNil(RemoteChord.strokes("line\nbreak"))
        XCTAssertNil(RemoteChord.strokes("é"))
        XCTAssertNil(RemoteChord.strokes(String(repeating: "a", count: 129)))
        XCTAssertNil(RemoteChord.strokes(""))
    }
}
