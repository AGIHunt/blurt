import XCTest
@testable import BlurtCore

final class TakeAudioTests: XCTestCase {
    private let sr = 16_000

    func testAnHourStaysSmallInMemory() {
        var a = TakeAudio(sampleRate: Double(sr))
        let minute = (0..<60).flatMap { [Float](repeating: Float($0), count: sr) }
        for _ in 0..<60 {
            a.append(minute)
            a.forget(before: a.count)
        }
        XCTAssertEqual(a.count, 3600 * sr)
        XCTAssertLessThanOrEqual(a.held.count, 300 * sr)
        // the same places as before anything left
        XCTAssertEqual(a.part(3550 * sr, 3551 * sr), [Float](repeating: 10, count: sr))
        XCTAssertEqual(a.part(3599 * sr, 3700 * sr).count, sr)
        XCTAssertTrue(a.part(0, sr).isEmpty)
    }

    func testWhatIsStillNeededStays() {
        // the recogniser is behind: macOS's takes over from the first piece not answered (standby)
        var a = TakeAudio(sampleRate: Double(sr))
        for i in 0..<400 {
            a.append([Float](repeating: Float(i), count: sr))
            a.forget(before: 30 * sr)
        }
        XCTAssertEqual(a.part(30 * sr, 31 * sr), [Float](repeating: 30, count: sr))
        XCTAssertTrue(a.part(29 * sr, 30 * sr).isEmpty)
    }

    /// Every piece of a long take joins all the ones before it (its context, the live words): an hour is about a thousand.
    func testAnHourOfPiecesJoinsInNoTime() {
        let texts = (0..<1000).map { $0 % 3 == 0 ? "我们先看一下 Claude Code 这边的进展，" : "然后把第 \($0) 个问题改完。" }
        let pauses = [Double?](repeating: 0.6, count: texts.count)
        let t0 = Date()
        for _ in 0..<10 { _ = DictationStitch.joinPieces(texts, pauses: pauses) }
        let ms = Date().timeIntervalSince(t0) * 100
        print("an hour's pieces joined in \(ms) ms")
        XCTAssertLessThan(ms, 250)
    }
}
