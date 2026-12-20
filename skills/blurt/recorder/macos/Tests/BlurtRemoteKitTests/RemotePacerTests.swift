@testable import BlurtRemoteKit
import XCTest

/// The same cases as pace.rs, and LocalPathTest.kt / DecoderStallTest.kt.
final class RemotePacerTests: XCTestCase {
    private let rate = 12_000_000        // 3 MB a second once paced

    private func pieces(_ n: Int, _ tag: UInt8) -> [Data] { Array(repeating: Data(repeating: tag, count: 1000), count: n) }

    func testAnOrdinaryFrameNeverWaits() {
        var p = RemotePacer()
        for i in 0..<120 {
            p.push(pieces(25, 1))
            XCTAssertEqual(p.take(now: Double(i) / 60, rate: rate).count, 25, "frame \(i)")
            XCTAssertTrue(p.isEmpty)
            XCTAssertNil(p.wait(rate: rate))
            XCTAssertEqual(p.left(rate: rate), 0)
        }
    }

    func testAKeyframeGoesInPartsAtTwiceTheRate() {
        var p = RemotePacer()
        p.push(pieces(150, 1))
        var sent = p.take(now: 0, rate: rate).count
        XCTAssertTrue((37...38).contains(sent), "\(sent)")
        XCTAssertEqual(p.left(rate: rate), 0.0375, accuracy: 0.001)
        var now = 0.0, most = 0
        while let w = p.wait(rate: rate) {
            now += w
            let n = p.take(now: now, rate: rate).count
            guard n > 0 else { return XCTFail("the wait it named was enough") }
            sent += n
            most = max(most, n)
        }
        XCTAssertEqual(sent, 150)
        XCTAssertLessThanOrEqual(most, 3)
        XCTAssertEqual(now, 0.04, accuracy: 0.01)
    }

    func testATimerThatWakesLateSendsNoMoreThanABurst() {
        var p = RemotePacer()
        p.push(pieces(300, 1))
        _ = p.take(now: 0, rate: rate)
        XCTAssertLessThanOrEqual(p.take(now: 1, rate: rate).count, 38)
    }

    func testWhatIsSentAgainGoesFirst() {
        var p = RemotePacer()
        p.push(pieces(60, 1))
        _ = p.take(now: 0, rate: rate)
        p.pushAgain(pieces(2, 2))
        XCTAssertEqual(p.take(now: 0.002, rate: rate).prefix(2).map { $0[0] }, [2, 2])
        p.clear()
        XCTAssertTrue(p.isEmpty)
    }

    func testALocalPathIsAskedThenOpenedAgainLessAndLessOften() {
        var p = RemoteLocalPath()
        p.heard(now: 100)
        XCTAssertEqual(p.tick(now: 101), .wait)
        XCTAssertEqual(p.tick(now: 102), .ask)
        XCTAssertFalse(p.lost)
        var opened: [Double] = []
        for t in stride(from: 103.0, through: 200, by: 1) where p.tick(now: t) == .reopen { opened.append(t) }
        XCTAssertTrue(p.lost)
        XCTAssertEqual(Array(opened.prefix(5)), [104, 107, 113, 125, 149])
        // heard again: the next time it goes, it's quick again
        p.heard(now: 200)
        p.lost = false
        XCTAssertEqual(p.tick(now: 201), .wait)
        XCTAssertEqual(p.tick(now: 204), .reopen)
    }

    func testADecoderThatGivesNothingIsStuckOneThatHoldsAFewIsNot() {
        var d = RemoteDecoderStall()
        for i in 0..<6 { d.went(now: Double(i) / 60) }
        XCTAssertFalse(d.stuck(now: 10), "some hold a few")
        d.went(now: 10)
        XCTAssertTrue(d.stuck(now: 10.1))
        d.clear()
        for i in 0..<20 { d.went(now: 20 + Double(i) / 60) }
        XCTAssertFalse(d.stuck(now: 21.5), "the second time it gets longer")
        XCTAssertTrue(d.stuck(now: 22.1))
        d.came()
        for i in 0..<20 { d.went(now: 30 + Double(i) / 60) }
        XCTAssertTrue(d.stuck(now: 31.1), "one that worked is judged afresh")
    }
}
