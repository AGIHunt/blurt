import XCTest
@testable import BlurtCore

final class MarkedTextTests: XCTestCase {
    // both as Safari's engine gave them, 2026-12-10 (a picture is U+FFFC)
    private let text = "排名第 2：\n\n关于介绍，看我之前的文章：\n\n当然，也有低分：\n原因：M1 Pro😀 被配了。\n\n还有预告：\n将支持对于已经输入的文字。"
    private let marked = "排名第 2：\n\u{FFFC}\n\n关于介绍，看我之前的文章：\n\n当然，也有低分：\n\u{FFFC}\n原因：M1 Pro😀 被配了。\n\n还有预告：\n将支持对于已经输入的文字。"

    private func sub(_ m: String, _ s: (from: Int, to: Int)) -> String { (m as NSString).substring(with: NSRange(location: s.from, length: s.to - s.from)) }

    func testEveryWordIsWhereTheMarkersHaveIt() throws {
        let p = try XCTUnwrap(MarkedText(text: text, marked: marked)), t = text as NSString
        for word in ["排名", "第 2：", "关于", "文章：", "低分：", "原因", "😀", "还有预告：", "已经输入", "文字。"] {
            let r = t.range(of: word), s = try XCTUnwrap(p.span(r), word)
            XCTAssertEqual(sub(marked, s), word)
            XCTAssertEqual(p.range(from: s.from, to: s.to), r, word)
        }
        let two = t.range(of: "当然，也有低分：\n原因"), s = try XCTUnwrap(p.span(two))
        XCTAssertEqual(sub(marked, s), "当然，也有低分：\n\u{FFFC}\n原因")
        XCTAssertEqual(p.range(from: s.from, to: s.to), two)
    }

    func testTheCursorComesBackWhereItWas() throws {
        let p = try XCTUnwrap(MarkedText(text: text, marked: marked)), t = text as NSString
        for i in 0...t.length where !(i < t.length && UTF16.isTrailSurrogate(t.character(at: i))) {
            let s = try XCTUnwrap(p.span(NSRange(location: i, length: 0)), "\(i)")
            XCTAssertEqual(p.range(from: s.from, to: s.to), NSRange(location: i, length: 0), "at \(i)")
        }
    }

    func testABreakGoesWithTheWords() throws {
        let p = try XCTUnwrap(MarkedText(text: "一二\n三四", marked: "一二\n三四"))
        XCTAssertEqual(p.span(NSRange(location: 1, length: 2)).map { sub("一二\n三四", $0) }, "二\n")
        XCTAssertEqual(p.span(NSRange(location: 2, length: 2)).map { sub("一二\n三四", $0) }, "\n三")
    }

    func testTheSignsOfAList() throws {
        let t = "前\n有序一\n1. 自己写的\n1 是数字\n\n列表\n软换行\n格一\t格二", m = "前\n1. 有序一\n1. 自己写的\n2. 1 是数字\n\n• 列表\n软换行\n格一\t格二"
        let p = try XCTUnwrap(MarkedText(text: t, marked: m))
        for word in ["有序一", "1. 自己", "1 是", "列表", "软换行", "格二"] {
            let s = try XCTUnwrap(p.span((t as NSString).range(of: word)), word)
            XCTAssertEqual(sub(m, s), word)
            XCTAssertEqual(p.range(from: s.from, to: s.to), (t as NSString).range(of: word), word)
        }
    }

    func testTheStartOfAListsLine() throws {
        let p = try XCTUnwrap(MarkedText(text: "前一\n有序", marked: "前一\n1. 有序"))      // 前一 ends at 2, its break at 3, 有 is at 6
        XCTAssertTrue(p.starts(6, as: 6))
        XCTAssertTrue(p.starts(3, as: 6))
        XCTAssertFalse(p.starts(2, as: 6), "the end of the line before")
        XCTAssertFalse(p.starts(1, as: 6))
        XCTAssertFalse(p.starts(7, as: 6))
        XCTAssertEqual(p.range(from: 3, to: 8), NSRange(location: 3, length: 2))
    }

    func testOtherTextsAndNothing() throws {
        XCTAssertNil(MarkedText(text: "一二三", marked: "一三"))
        XCTAssertNil(MarkedText(text: "一二", marked: "一二三"))
        XCTAssertNotNil(MarkedText(text: "a\u{A0}b", marked: "a b"))
        let empty = try XCTUnwrap(MarkedText(text: "", marked: "\u{FFFC}"))
        XCTAssertEqual(empty.range(from: 0, to: 0), NSRange(location: 0, length: 0))
        XCTAssertNil(empty.span(NSRange(location: 0, length: 3)))
    }
}
