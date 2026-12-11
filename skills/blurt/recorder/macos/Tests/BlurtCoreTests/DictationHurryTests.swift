import XCTest
@testable import BlurtCore

final class DictationHurryTests: XCTestCase {
    private func step(_ h: DictationHurry, _ t: Double, words: Double? = nil, can: Bool = true, asked: Bool = false, in sb: Bool = false) -> DictationHurry.Step {
        h.step(sinceStop: t, wordsIn: words, canStandby: can, standbyAsked: asked, standbyIn: sb)
    }

    func testPolishIsWaitedForThreeSeconds() {
        let h = DictationHurry(listAsked: false, cloud: false, seconds: 10)
        XCTAssertEqual(step(h, 2.9, words: 2), .wait)
        XCTAssertEqual(step(h, 3.0, words: 2), .type)
        // words that came late still get a second of polish
        XCTAssertEqual(step(h, 4.0, words: 0.5), .wait)
        XCTAssertEqual(step(h, 4.6, words: 1.0), .type)
    }

    func testALateSpeechModelGetsAStandby() {
        let h = DictationHurry(listAsked: false, cloud: false, seconds: 10)
        XCTAssertEqual(step(h, 1.9), .wait)
        XCTAssertEqual(step(h, 2.0), .startStandby)
        XCTAssertEqual(step(h, 2.5, asked: true), .wait)
        XCTAssertEqual(step(h, 3.0, asked: true, in: true), .wait)          // a little longer: its own words are better
        XCTAssertEqual(step(h, 3.5, asked: true, in: true), .typeStandby)
        // no macOS recogniser: the speech model is waited for (DictationTakeDeadline ends it)
        XCTAssertEqual(step(h, 30, can: false), .wait)
    }

    func testAListAskedForAndAServiceGetLonger() {
        XCTAssertEqual(DictationHurry(listAsked: true, cloud: false, seconds: 10).type, 4.5)
        XCTAssertEqual(DictationHurry(listAsked: false, cloud: true, seconds: 10).type, 3.0)
        XCTAssertEqual(DictationHurry(listAsked: false, cloud: true, seconds: 300).type, 4.5)
        XCTAssertEqual(DictationHurry(limit: 1, listAsked: false, cloud: false, seconds: 5).type, 1)
    }

    func testTheMachineIsKeptWithTheTake() throws {
        var m = DictationMachine.now()
        XCTAssertNotNil(m.memory)
        XCTAssertNotNil(m.load)
        m.idle = 900; m.asrWarm = false; m.polishWarm = true; m.load = 0.5
        XCTAssertEqual(DictationMachine(json: m.json), m)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(m.json))
        XCTAssertNil(DictationMachine(json: nil))
    }
}
