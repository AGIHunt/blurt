// Playing a dictation's recording in the history: what starts, stops and pauses it (BlurtCore/DictationPlayback.swift).
import XCTest
@testable import BlurtCore

final class DictationPlaybackTests: XCTestCase {
    let a = DictationPlayback.Source(id: "a", file: "/a.wav", duration: 10)
    let b = DictationPlayback.Source(id: "b", file: "/b.wav", duration: 4)

    /// tests/fixtures/dictation_playback.json: the desktop app's too
    func testTheSharedCases() throws {
        let all = try SharedCases.load("dictation_playback")
        let sources = (all["sources"] as! [String: [String: Any]]).mapValues {
            DictationPlayback.Source(id: $0["id"] as! String, file: $0["file"] as! String, duration: ($0["duration"] as! NSNumber).doubleValue)
        }
        for c in all["cases"] as! [[String: Any]] {
            var p = DictationPlayback()
            for (i, s) in (c["steps"] as! [[String: Any]]).enumerated() {
                let op = s["do"] as! [Any], at = "\(c["case"]!), step \(i): \(op)"
                let n = (op.last as? NSNumber)?.doubleValue ?? 0
                switch op[0] as! String {
                case "show": p.show((op[1] as? String).map { sources[$0]! })
                case "toggle": p.toggle()
                case "stop": p.stop()
                case "finished": p.finished()
                case "tick": p.tick(n)
                case "drag": p.drag(to: n)
                case "endDrag": p.endDrag()
                case "mic": p.mic(inUse: op[1] as! Bool)
                default: XCTFail(at)
                }
                if let x = s["playing"] as? Bool { XCTAssertEqual(p.playing, x, at) }
                if let x = s["audible"] as? Bool { XCTAssertEqual(p.audible, x, at) }
                if let x = s["canPlay"] as? Bool { XCTAssertEqual(p.canPlay, x, at) }
                if let x = s["position"] as? NSNumber { XCTAssertEqual(p.position, x.doubleValue, at) }
                if let x = s["duration"] as? NSNumber { XCTAssertEqual(p.duration, x.doubleValue, at) }
            }
        }
    }

    func testSpeed() {
        XCTAssertEqual(DictationPlayback.Speed(stored: nil), .normal)
        XCTAssertEqual(DictationPlayback.Speed(stored: 1.5), .fast)
        XCTAssertEqual(DictationPlayback.Speed(stored: 3), .normal)
        XCTAssertEqual(DictationPlayback.Speed(stored: "fast"), .normal)
        XCTAssertEqual(DictationPlayback.Speed.normal.next, .fast)
        XCTAssertEqual(DictationPlayback.Speed.fast.next, .normal)
        var p = DictationPlayback(speed: .fast)
        p.show(a)
        p.show(b)
        XCTAssertEqual(p.speed, .fast, "kept from one dictation to the next")
    }

    func testSpace() {
        var p = DictationPlayback()
        XCTAssertFalse(p.takesSpace(focus: .page, modifiers: false), "no recording")
        p.show(a)
        XCTAssertTrue(p.takesSpace(focus: .page, modifiers: false))
        XCTAssertFalse(p.takesSpace(focus: .typing, modifiers: false))
        XCTAssertFalse(p.takesSpace(focus: .control, modifiers: false))
        XCTAssertFalse(p.takesSpace(focus: .page, modifiers: true))
        // while the mic is in use Space is still the player's: nothing plays, and nothing beeps
        p.mic(inUse: true)
        XCTAssertTrue(p.takesSpace(focus: .page, modifiers: false))
    }
}
