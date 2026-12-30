import XCTest
@testable import BlurtCore

final class DictationEditTargetTests: XCTestCase {
    private typealias E = DictationEditTarget
    private func find(_ t: String, _ loc: Int, _ len: Int = 0, last: String? = nil) -> E.Target? {
        if case let .target(x) = E.find(in: t, selection: NSRange(location: loc, length: len), lastTyped: last) { return x }
        return nil
    }

    func testSelectionWins() {
        let t = find("one two three", 4, 3, last: "three")
        XCTAssertEqual(t, E.Target(kind: .selection, range: NSRange(location: 4, length: 3), text: "two", before: "one ", after: " three"))
    }

    func testBeforeTheCursorWithWhatWasJustSaid() {
        let t = find("Hi Tom. See you at three.\nBye", 25, last: "See you at three.")
        XCTAssertEqual(t?.text, "Hi Tom. See you at three.")
        XCTAssertEqual(t?.justSaid, "See you at three.")
        XCTAssertEqual(t?.after, "\nBye")
        XCTAssertEqual(find("你好", 2, last: "你好")?.justSaid, "")          // it is all of the target: nothing to mark
    }

    func testCursorInsideALineTakesTheRestOfIt() {
        let t = find("first line\nsecond line\nthird", 17)
        XCTAssertEqual(t?.text, "first line\nsecond line")
        // right after the last dictation: what follows was there before and isn't what is meant
        XCTAssertEqual(find("said this and more", 9, last: "said this")?.text, "said this")
        XCTAssertEqual(find("typed at the very start", 0)?.text, "typed at the very start")
    }

    func testBlankAndTooLong() {
        XCTAssertEqual(E.find(in: " \n ", selection: NSRange(location: 2, length: 0), lastTyped: nil), .blank)
        XCTAssertEqual(E.find(in: "", selection: NSRange(location: 9, length: 4), lastTyped: nil), .blank)
        let long = String(repeating: "a", count: E.selectionMax + 1)
        XCTAssertEqual(E.find(in: long, selection: NSRange(location: 0, length: long.count), lastTyped: nil), .tooLong)
        XCTAssertEqual((find(long, long.count)?.range), NSRange(location: long.count - E.beforeMax, length: E.beforeMax))
    }

    func testNeverCutsACharacter() {
        let s = "x" + String(repeating: "🐥", count: 1200)             // 2 units each: the cut lands inside one
        let t = find(s, (s as NSString).length)
        XCTAssertFalse(t?.text.unicodeScalars.contains("\u{FFFD}") ?? true)
        XCTAssertEqual((t?.text as NSString?)?.length, (t?.range.length))
        XCTAssertTrue(t?.text.allSatisfy { $0 == "🐥" } ?? false)
    }

    func testWhatWasSaidLastIsFollowed() {
        let t = find("Hi Tom. See you at three.", 25, last: "See you at three.")!
        XCTAssertEqual(E.justSaid(after: t, start: 19, result: "Hi Tom. See you at four."), "See you at four.")
        XCTAssertNil(E.justSaid(after: t, start: 3, result: "Hi Ann. See you at three."))
    }

    func testRetype() {
        XCTAssertTrue(E.canRetype("把第三行改成四点"))
        XCTAssertFalse(E.canRetype("two\nlines"))
        XCTAssertFalse(E.canRetype("👨‍👩‍👧"))
        XCTAssertFalse(E.canRetype(String(repeating: "a", count: 401)))
    }

    func testATerminalsScreen() {
        XCTAssertTrue(DictationEditTarget.shows("$ claude\n│ > 明天下午三点开会，把会议室\n│   订好 │", "明天下午三点开会，把会议室订好"))
        XCTAssertFalse(DictationEditTarget.shows("-- NORMAL --", "明天下午三点开会"))
        XCTAssertFalse(DictationEditTarget.shows("anything", " "))
    }

    func testLineBreaksKeepTheirLength() {
        for (a, b) in [("a\rb", "a\nb"), ("a\r\nb", "a\r\nb"), ("一\u{2028}二\r", "一\n二\n"), ("👨‍👩‍👧\rx", "👨‍👩‍👧\nx")] {
            XCTAssertEqual(Array(DictationEditTarget.plainBreaks(a).utf16), Array(b.utf16))
            XCTAssertEqual(DictationEditTarget.plainBreaks(a).utf16.count, a.utf16.count)
        }
    }

    func testTheSameWords() {
        XCTAssertTrue(E.sameWords("一段。\n二段", "一段。二段"))
        XCTAssertTrue(E.sameWords("@小明\u{A0}你好", "@小明 你好"))
        XCTAssertFalse(E.sameWords("三点", "点开"))
        XCTAssertFalse(E.sameWords("two words", "twowords"))
        XCTAssertFalse(E.sameWords("", "三点"))
        XCTAssertFalse(E.sameWords("\n", " "))
    }

    func testWalkingThereWithTheArrows() throws {
        let t = "明天😀三点开会。"                                       // the emoji is two units and one press
        let k = try XCTUnwrap(E.arrows(in: t, cursor: 9, to: (t as NSString).range(of: "三点")))
        XCTAssertEqual([k.move, k.select], [-3, 2])
        let f = try XCTUnwrap(E.arrows(in: t, cursor: 0, to: (t as NSString).range(of: "三点")))
        XCTAssertEqual([f.move, f.select], [5, 2])
        XCTAssertNil(E.arrows(in: String(repeating: "a", count: 500), cursor: 500, to: NSRange(location: 0, length: 2)))
    }
}
