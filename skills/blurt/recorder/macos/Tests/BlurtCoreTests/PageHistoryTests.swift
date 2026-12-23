import XCTest
@testable import BlurtCore

/// Back and Forward through the main window's pages (BlurtCore PageHistory).
final class PageHistoryTests: XCTestCase {
    func testBackAndForward() {
        var h = PageHistory<String>()
        XCTAssertFalse(h.canGoBack())
        XCTAssertNil(h.back(from: "home"))
        h.leave("home")                 // home → inbox → settings
        h.leave("inbox")
        XCTAssertEqual(h.back(from: "settings"), "inbox")
        XCTAssertEqual(h.back(from: "inbox"), "home")
        XCTAssertFalse(h.canGoBack())
        XCTAssertEqual(h.forward(from: "home"), "inbox")
        XCTAssertEqual(h.forward(from: "inbox"), "settings")
        XCTAssertFalse(h.canGoForward())
    }

    func testGoingSomewhereNewEndsWhatWasAhead() {
        var h = PageHistory<String>()
        h.leave("home")
        XCTAssertEqual(h.back(from: "inbox"), "home")
        h.leave("home")                 // home → cards
        XCTAssertFalse(h.canGoForward())
        XCTAssertEqual(h.back(from: "cards"), "home")
    }

    func testAPageThatIsGoneIsSteppedOver() {
        var h = PageHistory<String>()
        h.leave("home")
        h.leave("cards")                // turned off since
        XCTAssertEqual(h.back(from: "settings", where: { $0 != "cards" }), "home")
        XCTAssertFalse(h.canGoBack())
        var only = PageHistory<String>()
        only.leave("cards")
        XCTAssertFalse(only.canGoBack(where: { $0 != "cards" }))
        XCTAssertNil(only.back(from: "settings", where: { $0 != "cards" }))
    }

    func testTwoVisitsInARowAreOneStep() {
        var h = PageHistory<String>()
        h.leave("home"); h.leave("home")
        XCTAssertEqual(h.back(from: "inbox"), "home")
        XCTAssertFalse(h.canGoBack())
        for i in 0..<200 { h.leave("p\(i)") }
        var n = 0, at = "now"
        while let p = h.back(from: at) { at = p; n += 1 }
        XCTAssertEqual(n, PageHistory<String>.limit)
    }
}
