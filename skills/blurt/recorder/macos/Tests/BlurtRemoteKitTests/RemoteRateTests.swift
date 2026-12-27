// The picture's rate follows the network (docs/design/remote.md §Screen).
@testable import BlurtRemoteKit
import XCTest

final class RemoteRateTests: XCTestCase {
    func testAtHomeItStartsAtTheTop() {
        let r = RemoteRate(bitrate: 12_000_000, fps: 60)
        XCTAssertEqual(r.bitrate, 12_000_000)
        XCTAssertEqual(r.fps, 60)
    }

    func testAwayItStartsAtHalfAndClimbsWhenThePictureUsesIt() {
        var r = RemoteRate(bitrate: 4_000_000, fps: 30, away: true)
        XCTAssertEqual(r.bitrate, 2_000_000)
        for _ in 0..<30 { _ = r.update(frames: 30, lost: 0, busy: 0, rtt: 0.05, sent: r.bitrate) }
        XCTAssertEqual(r.bitrate, 4_000_000)
    }

    func testAStillScreenProvesNothing() {
        var r = RemoteRate(bitrate: 4_000_000, fps: 30, away: true)
        for _ in 0..<30 { XCTAssertFalse(r.update(frames: 0, lost: 0, busy: 0, rtt: 0.05, sent: 0)) }
        XCTAssertEqual(r.bitrate, 2_000_000)
    }

    func testAThinPipeBringsItDownToWhatGetsThrough() {
        var r = RemoteRate(bitrate: 4_000_000, fps: 30)
        for _ in 0..<12 { _ = r.update(frames: 8, lost: 0, busy: 5, backedUp: true, rtt: 0.05, sent: r.bitrate, delivered: 480_000) }
        XCTAssertLessThanOrEqual(r.bitrate, 480_000)
        XCTAssertGreaterThanOrEqual(r.bitrate, r.floor)
        XCTAssertLessThan(r.fps, 20, "fewer frames, each of them sharper")
    }

    func testOneLateFrameIsNoReasonToGiveUp() {
        var r = RemoteRate(bitrate: 4_000_000, fps: 30)
        XCTAssertFalse(r.update(frames: 30, lost: 1, busy: 1, rtt: 0.05, sent: 3_000_000))
    }

    func testRealLossAndAGrowingRoundTripBothCount() {
        var a = RemoteRate(bitrate: 4_000_000, fps: 30)
        XCTAssertTrue(a.update(frames: 20, lost: 3, busy: 0, rtt: 0.05, sent: 3_000_000))
        var b = RemoteRate(bitrate: 4_000_000, fps: 30)
        _ = b.update(frames: 30, lost: 0, busy: 0, rtt: 0.05, sent: 3_000_000)
        XCTAssertFalse(b.update(frames: 30, lost: 0, busy: 0, rtt: 0.6, sent: 3_000_000), "one long round trip is a swing")
        XCTAssertTrue(b.update(frames: 30, lost: 0, busy: 0, rtt: 0.6, sent: 3_000_000), "two in a row are a queue")
        // less arriving than went: a stall looks the same for one report, not for two
        var c = RemoteRate(bitrate: 4_000_000, fps: 30)
        _ = c.update(frames: 30, lost: 0, busy: 0, rtt: 0.05, sent: 3_000_000)
        XCTAssertFalse(c.update(frames: 30, lost: 0, busy: 0, rtt: 0.6, sent: 3_000_000, delivered: 2_000_000))
        XCTAssertTrue(c.update(frames: 30, lost: 0, busy: 0, rtt: 0.6, sent: 3_000_000, delivered: 2_000_000))
    }

    func testAHotspotsSwingingRoundTripKeepsThePicture() {
        var r = RemoteRate(bitrate: 4_000_000, fps: 30, away: true)
        for i in 0..<40 { _ = r.update(frames: 30, lost: 0, busy: 0, rtt: i % 2 == 0 ? 0.06 : 0.32, sent: r.bitrate) }
        XCTAssertGreaterThanOrEqual(r.bitrate, 2_000_000)
    }

    func testASwingOnAScreenBeingReadIsNoQueue() {
        // the founder's iPad on home Wi-Fi, 2026-12-28: a few hundred kbps in use, nothing lost, 12 Mbps brought to 200 kbps
        var r = RemoteRate(bitrate: 12_000_000, fps: 120)
        for i in 0..<240 {
            _ = r.update(frames: 5, lost: 0, busy: 0, rtt: i % 4 >= 2 ? 0.22 : 0.008, sent: 250_000, delivered: i % 4 == 2 ? 180_000 : 260_000)
        }
        XCTAssertEqual(r.bitrate, 12_000_000)
        XCTAssertEqual(r.fps, 120)
    }

    func testARadioAsleepBetweenTwoFramesIsNoQueue() {
        // the first try of that fix, on the iPad itself: cut at 90, 18 and 0 kbps sent, the answers late and nothing in yet
        var r = RemoteRate(bitrate: 12_000_000, fps: 120)
        for i in 0..<200 {
            _ = r.update(frames: 1, lost: 0, busy: 0, rtt: i % 9 == 0 ? 0.008 : 0.3, sent: [90_000, 17_600, 0][i % 3], delivered: [0, 60_000, 0][i % 3])
        }
        XCTAssertEqual(r.bitrate, 12_000_000)
    }

    func testFramesLostToAStallWhileLittleGoesCutNothing() {
        // the iPad again, half an hour in: 60 frames lost at 223 kbps sent, 2.3 Mbps halved, and halved again
        var r = RemoteRate(bitrate: 12_000_000, fps: 120)
        for i in 0..<200 {
            let stall = i % 10 == 9
            _ = r.update(frames: stall ? 70 : 10, lost: stall ? 60 : 0, busy: 0, rtt: 0.055, sent: 223_000, delivered: 448_000)
        }
        XCTAssertEqual(r.bitrate, 12_000_000)
        // the same with the rate in use is loss as ever
        XCTAssertTrue(r.update(frames: 70, lost: 60, busy: 0, rtt: 0.055, sent: 9_000_000, delivered: 5_000_000))
    }

    func testWhatAStallHeldBackIsNoShortfall() {
        var r = RemoteRate(bitrate: 12_000_000, fps: 120)
        for i in 0..<120 {
            let got = [10_000_000, 10_000_000, 8_200_000, 11_800_000][i % 4]
            _ = r.update(frames: 60, lost: 0, busy: 0, rtt: i % 4 == 2 ? 0.2 : 0.008, sent: 10_000_000, delivered: got)
        }
        XCTAssertEqual(r.bitrate, 12_000_000)
    }

    func testANetworkThatCantCarryEvenALittleStillBringsItDown() {
        var r = RemoteRate(bitrate: 12_000_000, fps: 120)
        _ = r.update(frames: 5, lost: 0, busy: 0, rtt: 0.008, sent: 2_000_000, delivered: 2_000_000)
        for _ in 0..<30 {
            let went = min(r.bitrate, 2_000_000)
            _ = r.update(frames: 5, lost: 0, busy: 0, rtt: 0.6, sent: went, delivered: min(went, 300_000))
        }
        XCTAssertLessThanOrEqual(r.bitrate, 400_000)
    }

    func testItClimbsFastToWhatGotThroughAMomentAgo() {
        var r = RemoteRate(bitrate: 12_000_000, fps: 120)
        for _ in 0..<5 { _ = r.update(frames: 60, lost: 0, busy: 0, rtt: 0.008, sent: 10_000_000, delivered: 10_000_000) }
        var before = r.bitrate
        for _ in 0..<8 {
            let b = r.bitrate
            if r.update(frames: 30, lost: 5, busy: 0, rtt: 0.008, sent: b, delivered: b) { before = b }
        }
        XCTAssertLessThan(r.bitrate, 8_000_000)
        for _ in 0..<4 { _ = r.update(frames: 60, lost: 0, busy: 0, rtt: 0.008, sent: r.bitrate, delivered: r.bitrate) }
        XCTAssertEqual(r.bitrate, min(before * 9 / 10, 10_000_000), "a few seconds, not a minute; still under where trouble began")
    }

    func testItDoesntClimbStraightBackIntoTrouble() {
        var r = RemoteRate(bitrate: 4_000_000, fps: 30)
        _ = r.update(frames: 8, lost: 0, busy: 5, backedUp: true, rtt: 0.05, sent: 1_000_000, delivered: 1_000_000)
        XCTAssertEqual(r.bitrate, 2_000_000)
        for _ in 0..<20 { _ = r.update(frames: 30, lost: 0, busy: 0, rtt: 0.05, sent: r.bitrate) }
        XCTAssertLessThanOrEqual(r.bitrate, 3_600_000)
        for _ in 0..<40 { _ = r.update(frames: 30, lost: 0, busy: 0, rtt: 0.05, sent: r.bitrate) }
        XCTAssertEqual(r.bitrate, 4_000_000, "and tries again in a while")
    }

    func testNeverBelowTheFloor() {
        var r = RemoteRate(bitrate: 1_000_000, fps: 15)
        for _ in 0..<40 { _ = r.update(frames: 1, lost: 1, busy: 9, rtt: nil, sent: 0, delivered: 1000) }
        XCTAssertEqual(r.bitrate, 200_000)
        XCTAssertEqual(r.fps, 10)
    }
}

final class RemotePairingRelayTests: XCTestCase {
    func testARelayGoesInTheCodeAndAStrangeOneStaysOut() {
        let p = RemotePairing(macID: "m", deviceID: "d", key: Data(repeating: 7, count: 32), macName: "Mac", port: 1, addresses: [], relay: "wss://relay.example.com")
        XCTAssertEqual(RemotePairing(url: p.url)?.relay, "wss://relay.example.com")
        var bad = p
        bad.relay = "https://relay.example.com"
        XCTAssertNil(RemotePairing(url: bad.url)?.relay)
        var none = p
        none.relay = nil
        XCTAssertEqual(RemotePairing(url: none.url)?.relay, nil)
    }
}
