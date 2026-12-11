// Playing a dictation's recording in the history: what starts, stops and pauses it (BlurtCore/DictationPlayback.swift).
import XCTest
@testable import BlurtCore

final class DictationPlaybackTests: XCTestCase {
    let a = DictationPlayback.Source(id: "a", file: "/a.wav", duration: 10)
    let b = DictationPlayback.Source(id: "b", file: "/b.wav", duration: 4)

    func playing(at t: Double = 3) -> DictationPlayback {
        var p = DictationPlayback()
        p.show(a)
        p.toggle()
        p.tick(t)
        return p
    }

    func testNothingPlaysByItself() {
        var p = DictationPlayback()
        XCTAssertFalse(p.canPlay)
        p.toggle()
        XCTAssertFalse(p.playing, "nothing to play")
        p.show(a)
        XCTAssertFalse(p.playing)
        p.toggle()
        XCTAssertTrue(p.audible)
        p.show(b)
        XCTAssertFalse(p.playing, "the next one waits for its button")
    }

    func testPauseKeepsThePlace() {
        var p = playing(at: 3)
        p.toggle()
        XCTAssertFalse(p.audible)
        p.tick(9)                               // a late tick of the player
        XCTAssertEqual(p.position, 3)
        p.toggle()
        XCTAssertEqual(p.position, 3)
        XCTAssertTrue(p.audible)
    }

    func testAnotherDictationStopsIt() {
        var p = playing()
        p.show(b)
        XCTAssertFalse(p.playing)
        XCTAssertEqual(p.position, 0)
        XCTAssertEqual(p.duration, 4)
        p = playing()
        p.show(nil)                             // several selected, or one without a recording
        XCTAssertFalse(p.playing)
        XCTAssertFalse(p.canPlay)
    }

    func testTheListReadAgainDoesNot() {
        var p = playing()
        p.show(a)
        XCTAssertTrue(p.audible)
        XCTAssertEqual(p.position, 3)
        // its recording is another file now
        p.show(.init(id: "a", file: "/a2.wav", duration: 10))
        XCTAssertFalse(p.playing)
    }

    func testThePageOrTheWindowGone() {
        var p = playing()
        p.stop()
        XCTAssertFalse(p.playing)
        XCTAssertEqual(p.position, 0)
        XCTAssertEqual(p.source, a)
    }

    func testTheMicrophonePausesItAndKeepsItFromStarting() {
        var p = playing()
        p.mic(inUse: true)
        XCTAssertFalse(p.audible)
        XCTAssertEqual(p.position, 3, "the place is kept")
        p.toggle()
        XCTAssertFalse(p.playing)
        p.show(b)
        p.toggle()
        XCTAssertFalse(p.playing, "nor another one")
        p.mic(inUse: false)
        XCTAssertFalse(p.playing, "it doesn't go on by itself")
        p.toggle()
        XCTAssertTrue(p.audible)
    }

    func testDragging() {
        var p = playing()
        p.drag(to: 6)
        XCTAssertFalse(p.audible)
        XCTAssertTrue(p.playing, "the button keeps saying Pause")
        p.tick(3.1)
        XCTAssertEqual(p.position, 6)
        p.finished()
        XCTAssertEqual(p.position, 6)
        p.endDrag()
        XCTAssertTrue(p.audible)
        // past the ends
        p.drag(to: -2)
        XCTAssertEqual(p.position, 0)
        p.drag(to: 99)
        XCTAssertEqual(p.position, 10)
        p.endDrag()
        XCTAssertFalse(p.playing, "let go at the end")
        // paused: only the place moves
        p.drag(to: 5)
        p.endDrag()
        XCTAssertFalse(p.playing)
        XCTAssertEqual(p.position, 5)
        // the mic comes into use under the pointer
        p.toggle()
        p.drag(to: 6)
        p.mic(inUse: true)
        p.endDrag()
        XCTAssertFalse(p.audible)
    }

    func testTheEnd() {
        var p = playing(at: 9.9)
        p.finished()
        XCTAssertFalse(p.playing)
        XCTAssertEqual(p.position, 0)
        p.drag(to: 10)
        p.endDrag()
        p.toggle()
        XCTAssertEqual(p.position, 0, "played again from the beginning")
        XCTAssertTrue(p.audible)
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
