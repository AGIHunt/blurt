import XCTest
@testable import BlurtCore

final class FieldPositionsTests: XCTestCase {
    // both as Chromium gave them, 2026-12-10
    private let text = "第一段很大。\n第三段😀加粗三点开会。\n• 列表一\n• 列表二三点\n软换行\n后面 @小明 末尾三点"
    private let own = "第一段很大。\n第三段😀加粗三点开会。• 列表一• 列表二三点软换行\n后面 @小明 末尾三点"

    func testEveryWordIsWhereTheBoxCountsIt() throws {
        let p = try XCTUnwrap(FieldPositions(text: text, own: own))
        let t = text as NSString, o = own as NSString
        for word in ["很大", "😀", "三点", "列表二", "软换行", "@小明", "末尾三点"] {
            for (a, b) in zip(all(word, t), all(word, o)) {
                XCTAssertEqual(p.inField(a), b, word)
                XCTAssertEqual(p.inText(b), a, word)
            }
        }
        XCTAssertEqual(all("三点", t).count, 3)
        XCTAssertNotEqual(all("三点", t).last, all("三点", o).last)
    }

    func testTheCursor() throws {
        let p = try XCTUnwrap(FieldPositions(text: "一二\n三四\n", own: "一二三四"))
        XCTAssertEqual(p.inText(NSRange(location: 4, length: 0)), NSRange(location: 6, length: 0))     // at the end: nothing after it
        XCTAssertEqual(p.inText(NSRange(location: 0, length: 0)), NSRange(location: 0, length: 0))
        XCTAssertEqual(p.inField(NSRange(location: 6, length: 0)), NSRange(location: 4, length: 0))
        XCTAssertEqual(p.inField(NSRange(location: 0, length: 5)), NSRange(location: 0, length: 4))    // over two paragraphs
        XCTAssertEqual(p.inText(NSRange(location: 99, length: 5)), NSRange(location: 6, length: 0))
    }

    func testTheEndOfAParagraph() throws {
        let p = try XCTUnwrap(FieldPositions(text: text, own: own)), t = text as NSString
        XCTAssertTrue(p.endsParagraph(NSMaxRange(t.range(of: "列表二三点"))))
        XCTAssertTrue(p.endsParagraph(NSMaxRange(t.range(of: "加粗三点开会。"))))
        XCTAssertFalse(p.endsParagraph(NSMaxRange(t.range(of: "软换行"))), "its break is counted")
        XCTAssertFalse(p.endsParagraph(t.range(of: "软换行").location), "the start of the next one")
        XCTAssertFalse(p.endsParagraph(t.length))
        XCTAssertFalse(p.endsParagraph(NSMaxRange(t.range(of: "开会"))))
    }

    func testTextsThatDontBelongTogether() {
        XCTAssertNil(FieldPositions(text: "一二三", own: "一三"))
        XCTAssertNil(FieldPositions(text: "一二", own: "一二三"))
        XCTAssertNil(FieldPositions(text: "一二三", own: ""))
        XCTAssertNotNil(FieldPositions(text: "", own: ""))
    }

    private func all(_ w: String, _ s: NSString) -> [NSRange] {
        var out: [NSRange] = [], from = 0
        while true {
            let r = s.range(of: w, options: .literal, range: NSRange(location: from, length: s.length - from))
            if r.location == NSNotFound { return out }
            out.append(r); from = NSMaxRange(r)
        }
    }
}
