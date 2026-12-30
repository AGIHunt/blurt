import XCTest
@testable import BlurtCore

final class DictationHurryTests: XCTestCase {
    private func step(_ h: DictationHurry, _ t: Double, words: Double? = nil, can: Bool = true, asked: Bool = false, in sb: Bool = false) -> DictationHurry.Step {
        h.step(sinceStop: t, wordsIn: words, canStandby: can, standbyAsked: asked, standbyIn: sb)
    }

    /// tests/fixtures/dictation_hurry.json: the desktop app's too
    func testTheSharedCases() throws {
        for c in try SharedCases.rows("dictation_hurry", "limits") {
            let h = DictationHurry(limit: c["limit"] as? Double, listAsked: c["list_asked"] as! Bool, cloud: c["cloud"] as! Bool, seconds: c["seconds"] as! Double,
                                   polish: (c["polish"] as? NSNumber)?.doubleValue)
            XCTAssertEqual(h.type, c["type"] as! Double, accuracy: 1e-9, c["case"] as! String)
        }
        for c in try SharedCases.rows("dictation_hurry", "waits") {
            let h = DictationHurry(limit: c["limit"] as? Double, listAsked: false, cloud: false, seconds: 10, polish: (c["polish"] as? NSNumber)?.doubleValue)
            XCTAssertEqual(step(h, c["t"] as! Double, words: c["words_in"] as? Double, can: false), c["want"] as? String == "type" ? .type : .wait, c["case"] as! String)
        }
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
