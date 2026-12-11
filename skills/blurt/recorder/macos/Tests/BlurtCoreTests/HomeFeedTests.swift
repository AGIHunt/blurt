import XCTest
@testable import BlurtCore

/// Home's timeline and the keyboard's walk over the page (HomeFeed.swift).
final class HomeFeedTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    /// 2026-11-16 12:00 +08:00, minus `h` hours.
    private func at(_ h: Double) -> Date {
        let noon = cal.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 12))!
        return noon.addingTimeInterval(-h * 3600)
    }

    private func d(_ k: String, _ h: Double) -> HomeFeed.Entry { .init(kind: .dictation, key: k, time: at(h), source: "Slack", text: k) }
    private func c(_ k: String, _ h: Double) -> HomeFeed.Entry { .init(kind: .card, key: k, time: at(h), source: "Snap") }
    private func i(_ k: String, _ h: Double) -> HomeFeed.Entry { .init(kind: .item, key: k, time: at(h), source: "BA-1", text: k) }

    // MARK: merge

    func testOneTimelineNewestFirstWhateverTheListsOrder() {
        let f = HomeFeed.merge(dictations: [d("d2", 5), d("d1", 1)], cards: [c("c1", 3)], items: [i("i1", 2), i("i2", 8)])
        XCTAssertEqual(f.entries.map(\.id), ["dictation:d1", "item:i1", "card:c1", "dictation:d2", "item:i2"])
        XCTAssertEqual(f.kinds, [.dictation, .card, .item])
        XCTAssertTrue(f.cut.isEmpty)
    }

    func testRowsOfOneMomentKeepTheCapabilitiesOrder() {
        let f = HomeFeed.merge(dictations: [d("b", 1), d("a", 1)], cards: [c("c", 1)], items: [i("i", 1)])
        XCTAssertEqual(f.entries.map(\.id), ["dictation:a", "dictation:b", "card:c", "item:i"])
    }

    func testTheCutSaysWhichKindsHaveMore() {
        let ds = (0..<50).map { d("d\($0)", Double($0)) }
        let f = HomeFeed.merge(dictations: ds, cards: [c("c1", 0.5)], items: [i("old", 400)], limit: 40)
        XCTAssertEqual(f.entries.count, 40)
        XCTAssertEqual(f.entries.first?.id, "dictation:d0")
        XCTAssertEqual(f.entries[1].id, "card:c1")
        XCTAssertEqual(f.kinds, [.dictation, .card, .item])      // the item is not among the 40, but it has its link
        XCTAssertEqual(f.cut, [.dictation, .item])
    }

    func testAnOffCapabilitysRowsAreLeftOut() {
        let f = HomeFeed.merge(dictations: [d("d1", 1)], cards: [c("c1", 2)], items: [i("i1", 3)], off: [.cards, .recording])
        XCTAssertEqual(f.entries.map(\.id), ["dictation:d1"])
        XCTAssertEqual(f.kinds, [.dictation])
        let none = HomeFeed.merge(dictations: [d("d1", 1)], cards: [], items: [], off: [.dictation])
        XCTAssertTrue(none.isEmpty)
        XCTAssertTrue(none.kinds.isEmpty)
    }

    func testACardListedTwiceShowsOnce() {
        let f = HomeFeed.merge(dictations: [], cards: [c("s#1", 1), c("s#1", 1), c("s#2", 2)], items: [])
        XCTAssertEqual(f.entries.map(\.key), ["s#1", "s#2"])
    }

    func testNothingMadeYetIsAnEmptyFeed() {
        let f = HomeFeed.merge(dictations: [], cards: [], items: [])
        XCTAssertTrue(f.isEmpty)
        XCTAssertEqual(HomeFeed.days(f.entries, calendar: cal), [])
    }

    func testAKindBelongsToItsCapability() {
        XCTAssertEqual(HomeFeed.Kind.dictation.capability, .dictation)
        XCTAssertEqual(HomeFeed.Kind.card.capability, .cards)
        XCTAssertEqual(HomeFeed.Kind.item.capability, .recording)
    }

    // MARK: days

    func testRowsFallUnderTheirDaysInTheUsersCalendar() {
        // noon, 11:00 and 00:30 today; 23:30 yesterday; three days ago
        let es = [d("a", 0), i("b", 1), c("c", 11.5), d("y", 12.5), d("old", 72)]
        let days = HomeFeed.days(es, calendar: cal)
        XCTAssertEqual(days.map { $0.rows.map(\.key) }, [["a", "b", "c"], ["y"], ["old"]])
        XCTAssertEqual(days[0].day, cal.startOfDay(for: at(0)))
        XCTAssertEqual(days[1].day, cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: at(0))))
    }

    // MARK: the keyboard's walk

    private let walk = HomeFeed.Walk(cards: [.dictation, .cards, .recording, .phone], columns: 4, fixes: [.cards, .screenText], links: ["manage"],
                                     entries: ["dictation:a", "card:b"], closing: ["all.dictation"])

    func testDownGoesFromACardToItsFixThenLineByLine() {
        XCTAssertEqual(walk.fixes, [.cards])                    // a feature that is off has no card, so no fix
        XCTAssertEqual(walk.vertical(from: nil, down: true), .card(.dictation))
        XCTAssertEqual(walk.vertical(from: nil, down: false), .link("all.dictation"))
        XCTAssertEqual(walk.vertical(from: .card(.dictation), down: true), .link("manage"))
        XCTAssertEqual(walk.vertical(from: .card(.cards), down: true), .fix(.cards))
        XCTAssertEqual(walk.vertical(from: .fix(.cards), down: true), .link("manage"))
        XCTAssertEqual(walk.vertical(from: .fix(.cards), down: false), .card(.cards))
        XCTAssertEqual(walk.vertical(from: .link("manage"), down: true), .entry("dictation:a"))
        XCTAssertEqual(walk.vertical(from: .link("manage"), down: false), .card(.dictation))
        XCTAssertEqual(walk.vertical(from: .entry("card:b"), down: true), .link("all.dictation"))
        // the ends hold: no wrapping
        XCTAssertEqual(walk.vertical(from: .card(.phone), down: false), .card(.phone))
        XCTAssertEqual(walk.vertical(from: .link("all.dictation"), down: true), .link("all.dictation"))
    }

    func testAcrossTheCards() {
        XCTAssertEqual(walk.horizontal(from: .card(.dictation), right: true), .card(.cards))
        XCTAssertEqual(walk.horizontal(from: .fix(.cards), right: true), .card(.recording))
        XCTAssertEqual(walk.horizontal(from: .card(.phone), right: true), .card(.phone))
        XCTAssertEqual(walk.horizontal(from: .card(.dictation), right: false), .card(.dictation))
        XCTAssertEqual(walk.horizontal(from: .entry("card:b"), right: true), .entry("card:b"))
    }

    /// Five cards in a narrow window: three and two.
    func testCardsInTwoRows() {
        let w = HomeFeed.Walk(cards: Capability.allCases, columns: 3, entries: ["card:b"])
        XCTAssertEqual(w.vertical(from: .card(.dictation), down: true), .card(.recording))
        XCTAssertEqual(w.vertical(from: .card(.screenText), down: true), .card(.phone))         // the last of a shorter row
        XCTAssertEqual(w.vertical(from: .card(.phone), down: true), .entry("card:b"))
        XCTAssertEqual(w.vertical(from: .card(.phone), down: false), .card(.cards))
        XCTAssertEqual(w.vertical(from: .entry("card:b"), down: false), .card(.recording))
    }

    func testHowManyCardsInARow() {
        func n(_ cards: Int, _ width: Double) -> Int { HomeFeed.columns(cards: cards, width: width, least: 140, gap: 10) }
        XCTAssertEqual(n(5, 760), 5)
        XCTAssertEqual(n(5, 640), 3)
        XCTAssertEqual(n(4, 640), 4)
        XCTAssertEqual(n(4, 560), 2)
        XCTAssertEqual(n(1, 760), 4)            // one card isn't as wide as the page
        XCTAssertEqual(n(3, 460), 3)
        XCTAssertEqual(n(5, 100), 1)
    }

    func testTabVisitsCardsFixesLinksAndTheTimelineAsOneStop() {
        XCTAssertEqual(walk.tabs(current: nil), [.card(.dictation), .card(.cards), .fix(.cards), .card(.recording), .card(.phone), .link("manage"),
                                                 .entry("dictation:a"), .link("all.dictation")])
        XCTAssertEqual(walk.tab(from: nil, forward: true), .card(.dictation))
        XCTAssertEqual(walk.tab(from: .link("manage"), forward: true), .entry("dictation:a"))
        // from a row inside the timeline Tab leaves the timeline
        XCTAssertEqual(walk.tab(from: .entry("card:b"), forward: true), .link("all.dictation"))
        XCTAssertEqual(walk.tab(from: .entry("card:b"), forward: false), .link("manage"))
        XCTAssertEqual(walk.tab(from: .link("all.dictation"), forward: true), .card(.dictation))
        XCTAssertEqual(walk.tab(from: .card(.dictation), forward: false), .link("all.dictation"))
    }

    func testTheKeyboardStaysPutWhenThePageChangesUnderIt() {
        XCTAssertEqual(walk.keep(.card(.cards)), .card(.cards))
        XCTAssertEqual(walk.keep(.card(.screenText)), .card(.dictation))        // turned off under the keyboard
        XCTAssertEqual(HomeFeed.Walk(cards: [.cards]).keep(.fix(.cards)), .card(.cards))        // fixed
        XCTAssertEqual(walk.keep(.entry("item:gone")), .entry("dictation:a"))
        XCTAssertNil(walk.keep(.link("inbox")))
        XCTAssertNil(walk.keep(nil))
        XCTAssertNil(HomeFeed.Walk(cards: []).keep(.entry("x")))
        XCTAssertNil(HomeFeed.Walk(cards: []).keep(.card(.cards)))
    }

    func testScreenTextRowsJoinTheTimelineInTheCapabilitiesOrder() {
        let st = HomeFeed.Entry(kind: .screenText, key: "s1", time: at(1), source: "Screen Text", text: "hello")
        let f = HomeFeed.merge(dictations: [d("d1", 1)], cards: [c("c1", 1)], screenTexts: [st], items: [i("i1", 1)])
        XCTAssertEqual(f.entries.map(\.kind), [.dictation, .card, .screenText, .item])
        XCTAssertEqual(f.kinds, [.dictation, .card, .screenText, .item])
        let off = HomeFeed.merge(dictations: [], cards: [], screenTexts: [st], items: [], off: [.screenText])
        XCTAssertTrue(off.isEmpty)
    }
}
