import BlurtRemoteKit
import XCTest
@testable import BlurtRemote

final class PadEngineTests: XCTestCase {
    private func t(_ id: Int, _ x: CGFloat, _ y: CGFloat) -> PadTouch { PadTouch(id: id, x: x, y: y) }

    func testTapClicks() {
        let e = PadEngine()
        XCTAssertEqual(e.began([t(1, 100, 100)], at: 0), [])
        XCTAssertEqual(e.ended([1], at: 0.1), [.click(.left), .haptic(.tap)])
    }

    func testRestingThumbNeverClicks() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 100)], at: 0)
        XCTAssertEqual(e.ended([1], at: 0.3), [])
    }

    func testMoveHasNoClick() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 100)], at: 0)
        _ = e.moved([t(1, 110, 100)], at: 0.05)
        let o = e.moved([t(1, 120, 100)], at: 0.06)
        guard case .move? = o.first else { return XCTFail("\(o)") }
        XCTAssertEqual(e.ended([1], at: 0.1), [])
    }

    func testDoubleTapIsTwoClicks() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 100)], at: 0)
        _ = e.ended([1], at: 0.08)
        _ = e.began([t(1, 102, 100)], at: 0.2)
        XCTAssertEqual(e.ended([1], at: 0.26), [.click(.left), .haptic(.tap)])
    }

    func testTapThenMoveDragsAndSurvivesALift() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 100)], at: 0)
        _ = e.ended([1], at: 0.08)
        _ = e.began([t(1, 100, 100)], at: 0.2)
        XCTAssertEqual(e.moved([t(1, 120, 100)], at: 0.25), [.button(.left, down: true), .haptic(.grab)])
        XCTAssertEqual(e.ended([1], at: 0.4), [])
        _ = e.began([t(1, 50, 50)], at: 0.6)    // a new stroke, still dragging
        guard case .move? = e.moved([t(1, 60, 50)], at: 0.62).first else { return XCTFail() }
        XCTAssertEqual(e.ended([1], at: 0.7), [])
        XCTAssertEqual(e.tick(at: 1.2), [.button(.left, down: false), .haptic(.release)])
    }

    func testHoldThenLiftIsRightClick() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 100)], at: 0)
        XCTAssertEqual(e.tick(at: 0.45), [.haptic(.grab)])
        XCTAssertEqual(e.ended([1], at: 0.6), [.click(.right), .haptic(.tap)])
    }

    func testAPalmStartsNothing() {
        let e = PadEngine()
        XCTAssertEqual(e.began([], at: 0), [])
        _ = e.began([t(1, 100, 100)], at: 0.1)
        XCTAssertEqual(e.moved([t(1, 200, 100)], at: 0.2), [], "no three-finger swipe from nowhere")
    }

    func testLiftingOneOfThreeFingersSwipesNothing() {
        let e = PadEngine()
        _ = e.began([t(1, 0, 300), t(2, 100, 300), t(3, 300, 300)], at: 0)
        _ = e.ended([3], at: 0.1)
        XCTAssertEqual(e.moved([t(1, 0, 300), t(2, 100, 300)], at: 0.2), [])
    }

    func testRestingThumbNeverRightClicks() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 100)], at: 0)
        _ = e.tick(at: 0.45)
        XCTAssertEqual(e.ended([1], at: 2), [])
    }

    func testATouchLongAfterAFlingClicks() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 300), t(2, 160, 300)], at: 0)
        var y: CGFloat = 300
        for i in 0...6 {
            y -= 20
            _ = e.moved([t(1, 100, y), t(2, 160, y)], at: 0.02 + Double(i) * 0.016)
        }
        _ = e.ended([1, 2], at: 0.13)
        XCTAssertEqual(e.began([t(1, 100, 100)], at: 5), [])
        XCTAssertEqual(e.ended([1], at: 5.05), [.click(.left), .haptic(.tap)])
    }

    func testHoldThenMoveDrags() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 100)], at: 0)
        XCTAssertEqual(e.tick(at: 0.45), [.haptic(.grab)])
        XCTAssertEqual(e.moved([t(1, 100, 120)], at: 0.5), [.button(.left, down: true)])
        guard case .move? = e.moved([t(1, 100, 130)], at: 0.52).first else { return XCTFail() }
        XCTAssertEqual(e.ended([1], at: 0.6), [])
        XCTAssertEqual(e.tick(at: 1.1), [.button(.left, down: false), .haptic(.release)], "a long drag can take a new stroke first")
    }

    func testOneFingerAlongTheEdgeScrolls() {
        let e = PadEngine()
        e.scrollEdge = 374...400
        _ = e.began([t(1, 390, 100)], at: 0)
        XCTAssertEqual(e.moved([t(1, 390, 120)], at: 0.05), [.edgeScroll(true), .scroll(0, 0, .began)])
        // further than two fingers go, and only up and down: a thumb's arc is no sideways scroll
        XCTAssertEqual(e.moved([t(1, 384, 130)], at: 0.07), [.scroll(0, Float(10 * e.scrollGain * PadEngine.edgeGain), .changed)])
        // its mark goes out with it; a two-finger scroll never lights it
        XCTAssertEqual(e.ended([1], at: 0.5).prefix(2), [.scroll(0, 0, .ended), .edgeScroll(false)])
    }

    func testALeaningThumbAlongTheEdgeScrolls() {
        let e = PadEngine()
        e.scrollEdge = 366...400
        _ = e.began([t(1, 390, 100)], at: 0)
        XCTAssertEqual(e.moved([t(1, 378, 110)], at: 0.05).first, .edgeScroll(true), "12 across and 10 down")
    }

    func testAThumbThatRestedOnTheEdgeScrolls() {
        let e = PadEngine()
        e.touchMode = true
        e.scrollEdge = 366...400
        _ = e.began([t(1, 390, 100)], at: 0)
        XCTAssertEqual(e.tick(at: 0.45), [.haptic(.grab)], "the pointer stays: it may yet be a scroll, at the pointer")
        XCTAssertEqual(e.moved([t(1, 390, 120)], at: 0.8), [.edgeScroll(true), .scroll(0, 0, .began)])
    }

    func testHeldOnTheEdgeIsStillARightClickAndADragAcross() {
        let e = PadEngine()
        e.touchMode = true
        e.scrollEdge = 366...400
        let p = CGPoint(x: 390, y: 100)
        _ = e.began([t(1, 390, 100)], at: 0)
        _ = e.tick(at: 0.45)
        XCTAssertEqual(e.ended([1], at: 0.6), [.pointAt(p), .click(.right), .haptic(.tap)])
        _ = e.began([t(2, 390, 100)], at: 2)
        _ = e.tick(at: 2.45)
        XCTAssertEqual(e.moved([t(2, 370, 101)], at: 2.6), [.pointAt(p), .button(.left, down: true)])
    }

    func testTwoFingerScrollIsNoEdgeScroll() {
        let o = zooms(from: (CGPoint(x: 150, y: 200), CGPoint(x: 200, y: 200)), to: (CGPoint(x: 150, y: 400), CGPoint(x: 200, y: 400)))
        XCTAssertTrue(o.contains(.scroll(0, 0, .began)))
        XCTAssertFalse(o.contains { if case .edgeScroll = $0 { true } else { false } }, "\(o)")
    }

    func testAcrossTheEdgeIsThePointer() {
        let e = PadEngine()
        e.scrollEdge = 374...400
        _ = e.began([t(1, 390, 100)], at: 0)
        _ = e.moved([t(1, 370, 102)], at: 0.05)
        guard case .move? = e.moved([t(1, 360, 104)], at: 0.07).first else { return XCTFail() }
    }

    func testATapOnTheEdgeStillClicks() {
        let e = PadEngine()
        e.scrollEdge = 374...400
        _ = e.began([t(1, 390, 100)], at: 0)
        XCTAssertEqual(e.ended([1], at: 0.08), [.click(.left), .haptic(.tap)])
    }

    func testTwoFingerTapRightClicks() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 100), t(2, 160, 100)], at: 0)
        _ = e.ended([1], at: 0.08)
        XCTAssertEqual(e.ended([2], at: 0.1), [.click(.right), .haptic(.tap)])
    }

    func testTwoFingerScrollFlingsAndATouchStopsIt() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 300), t(2, 160, 300)], at: 0)
        XCTAssertEqual(e.moved([t(1, 100, 290), t(2, 160, 290)], at: 0.02), [.scroll(0, 0, .began)])
        var y: CGFloat = 290
        for i in 1...6 {
            y -= 20
            _ = e.moved([t(1, 100, y), t(2, 160, y)], at: 0.02 + Double(i) * 0.016)
        }
        let o = e.ended([1, 2], at: 0.13)
        XCTAssertEqual(o.first, .scroll(0, 0, .ended))
        guard case .fling? = o.last else { return XCTFail("\(o)") }
        XCTAssertEqual(e.began([t(1, 100, 100)], at: 0.3), [.scrollStop])
        XCTAssertEqual(e.ended([1], at: 0.35), [], "the touch that stopped it isn't a click")
    }

    func testThreeFingerSwipes() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 300), t(2, 150, 300), t(3, 200, 300)], at: 0)
        let o = e.moved([t(1, 100, 200), t(2, 150, 200), t(3, 200, 200)], at: 0.1)
        XCTAssertEqual(o, [.system(.missionControl), .haptic(.grab)])
        XCTAssertEqual(e.moved([t(1, 100, 100), t(2, 150, 100), t(3, 200, 100)], at: 0.2), [], "once per swipe")
    }

    func testThirdFingerLandingLateStillSwipes() {
        for wobble: CGFloat in [10, 40] {   // two fingers that scrolled, or spread, a little first
            let e = PadEngine()
            _ = e.began([t(1, 100, 300), t(2, 160, 300)], at: 0)
            _ = e.moved([t(1, 100 - wobble, 300), t(2, 160 + wobble, 300 + wobble)], at: 0.02)
            _ = e.began([t(3, 220, 300)], at: 0.04)
            let o = e.moved([t(1, 40, 300), t(2, 100, 300), t(3, 160, 300)], at: 0.1)
            XCTAssertEqual(o.first, .system(.spaceRight), "\(o)")
        }
    }

    func testPinchZooms() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 300), t(2, 200, 300)], at: 0)
        _ = e.moved([t(1, 70, 300), t(2, 230, 300)], at: 0.05)
        XCTAssertEqual(e.moved([t(1, 40, 300), t(2, 260, 300)], at: 0.1), [.system(.zoomIn), .haptic(.step)])
    }

    /// every zoom step a two-finger gesture sends, fed as a straight path in small moves like a real finger's
    private func zooms(_ e: PadEngine = PadEngine(), from a: (CGPoint, CGPoint), to b: (CGPoint, CGPoint), steps n: Int = 30) -> [PadOutput] {
        var out = e.began([t(1, a.0.x, a.0.y), t(2, a.1.x, a.1.y)], at: 0)
        for i in 1...n {
            let f = CGFloat(i) / CGFloat(n)
            out += e.moved([t(1, a.0.x + (b.0.x - a.0.x) * f, a.0.y + (b.0.y - a.0.y) * f),
                            t(2, a.1.x + (b.1.x - a.1.x) * f, a.1.y + (b.1.y - a.1.y) * f)], at: Double(i) * 0.012)
        }
        return out + e.ended([1, 2], at: Double(n) * 0.012 + 0.05)
    }

    private func count(_ m: RemoteSystemMove, in o: [PadOutput]) -> Int { o.filter { $0 == .system(m) }.count }

    func testASpreadWithTheThumbHeldStillZoomsIn() {
        // thumb and finger start close, the thumb stays put and the finger goes out: the middle moves half as far as they come apart
        let o = zooms(from: (CGPoint(x: 150, y: 400), CGPoint(x: 190, y: 360)), to: (CGPoint(x: 150, y: 400), CGPoint(x: 250, y: 300)))
        XCTAssertGreaterThanOrEqual(count(.zoomIn, in: o), 2, "\(o)")
        XCTAssertFalse(o.contains { if case .scroll = $0 { true } else { false } }, "never a scroll: \(o)")
        XCTAssertEqual(count(.zoomOut, in: o), 0)
    }

    func testASpreadFromCloseZoomsAsReadilyAsAPinchFromWide() {
        // the same ratio either way, 60 ↔ 150 apart: as many steps out as in
        let a = (CGPoint(x: 170, y: 300), CGPoint(x: 230, y: 300)), b = (CGPoint(x: 125, y: 300), CGPoint(x: 275, y: 300))
        let out = count(.zoomIn, in: zooms(from: a, to: b)), back = count(.zoomOut, in: zooms(from: b, to: a))
        XCTAssertGreaterThanOrEqual(out, 2)
        XCTAssertEqual(out, back)
    }

    func testASmallSpreadFromCloseIsAZoomStep() {
        // 60 → 85 apart was nothing before: it took 61 pt, twice the starting span, for the first step
        let o = zooms(from: (CGPoint(x: 170, y: 300), CGPoint(x: 230, y: 300)), to: (CGPoint(x: 158, y: 300), CGPoint(x: 243, y: 300)))
        XCTAssertEqual(count(.zoomIn, in: o), 1, "\(o)")
    }

    func testASpreadAfterTheHandDriftedStillZooms() {
        // the hand was still settling when the fingers landed (8 pt of drift: a scroll), then they spread
        let e = PadEngine()
        _ = e.began([t(1, 150, 400), t(2, 190, 360)], at: 0)
        var o = e.moved([t(1, 156, 405), t(2, 196, 365)], at: 0.02)
        XCTAssertEqual(o, [.scroll(0, 0, .began)])
        for i in 1...20 { o += e.moved([t(1, 156, 405), t(2, 196 + CGFloat(i) * 3, 365 - CGFloat(i) * 3)], at: 0.02 + Double(i) * 0.012) }
        XCTAssertGreaterThanOrEqual(count(.zoomIn, in: o), 1, "\(o)")
        XCTAssertEqual(e.ended([1, 2], at: 0.4), [], "and no fling of the scroll it started as")
    }

    func testAScrollWhoseFingersDriftNeverZooms() {
        // a long scroll with the fingers coming 30 pt apart on the way
        let o = zooms(from: (CGPoint(x: 150, y: 200), CGPoint(x: 200, y: 200)), to: (CGPoint(x: 140, y: 500), CGPoint(x: 220, y: 500)))
        XCTAssertEqual(count(.zoomIn, in: o) + count(.zoomOut, in: o), 0, "\(o)")
        XCTAssertTrue(o.contains(.scroll(0, 0, .began)))
    }

    func testATwoFingerTapWithAWobbleIsStillARightClick() {
        let e = PadEngine()
        _ = e.began([t(1, 150, 300), t(2, 200, 300)], at: 0)
        _ = e.moved([t(1, 148, 301), t(2, 203, 299)], at: 0.05)
        XCTAssertEqual(e.ended([1, 2], at: 0.12), [.click(.right), .haptic(.tap)])
    }

    func testWithTheScreenShowingAPinchZoomsTheView() {
        let e = PadEngine()
        e.pinchZoomsView = true
        _ = e.began([t(1, 100, 300), t(2, 200, 300)], at: 0)
        _ = e.moved([t(1, 80, 300), t(2, 220, 300)], at: 0.05)     // 100 → 140 apart: past the threshold
        guard case let .view(f, dx, dy, at)? = e.moved([t(1, 60, 300), t(2, 240, 300)], at: 0.1).first else { return XCTFail() }
        XCTAssertEqual(f, 180 / 140, accuracy: 0.001)
        XCTAssertEqual(dx, 0); XCTAssertEqual(dy, 0)
        XCTAssertEqual(at, CGPoint(x: 150, y: 300))
        XCTAssertEqual(e.ended([1, 2], at: 0.2), [.viewEnd])
    }

    func testWithTheZoomKeyHeldAPinchOverThePictureZoomsTheComputer() {
        // ⌘ (or Ctrl) held: the computer's zoom, in the same steps as with no picture, and the view stays as it is
        let e = PadEngine()
        e.pinchZoomsView = true
        e.computerZoomHeld = { true }
        let o = zooms(e, from: (CGPoint(x: 170, y: 300), CGPoint(x: 230, y: 300)), to: (CGPoint(x: 125, y: 300), CGPoint(x: 275, y: 300)))
        XCTAssertGreaterThanOrEqual(count(.zoomIn, in: o), 2, "\(o)")
        XCTAssertFalse(o.contains { if case .view = $0 { true } else { false } }, "the picture doesn't zoom: \(o)")
    }

    func testWithTheZoomKeyLetGoAPinchOverThePictureZoomsItAgain() {
        var held = true
        let e = PadEngine()
        e.pinchZoomsView = true
        e.computerZoomHeld = { held }
        _ = zooms(e, from: (CGPoint(x: 170, y: 300), CGPoint(x: 230, y: 300)), to: (CGPoint(x: 125, y: 300), CGPoint(x: 275, y: 300)))
        held = false
        let o = zooms(e, from: (CGPoint(x: 170, y: 300), CGPoint(x: 230, y: 300)), to: (CGPoint(x: 125, y: 300), CGPoint(x: 275, y: 300)))
        XCTAssertEqual(count(.zoomIn, in: o), 0, "\(o)")
        XCTAssertTrue(o.contains { if case .view = $0 { true } else { false } })
    }

    func testWithTheZoomKeyHeldTwoFingersStillScroll() {
        let e = PadEngine()
        e.pinchZoomsView = true
        e.computerZoomHeld = { true }
        let o = zooms(e, from: (CGPoint(x: 150, y: 200), CGPoint(x: 200, y: 200)), to: (CGPoint(x: 150, y: 400), CGPoint(x: 200, y: 400)))
        XCTAssertTrue(o.contains(.scroll(0, 0, .began)))
        XCTAssertEqual(count(.zoomIn, in: o) + count(.zoomOut, in: o), 0, "\(o)")
    }

    func testWithThePictureTwoFingersScrollTheMacUnderThem() {
        let e = PadEngine()
        e.pinchZoomsView = true
        e.touchMode = true
        _ = e.began([t(1, 100, 300), t(2, 200, 300)], at: 0)
        XCTAssertEqual(e.moved([t(1, 100, 320), t(2, 200, 320)], at: 0.05), [.pointAt(CGPoint(x: 150, y: 300)), .scroll(0, 0, .began)])
        guard case let .scroll(_, dy, .changed)? = e.moved([t(1, 100, 340), t(2, 200, 340)], at: 0.08).first else { return XCTFail() }
        XCTAssertGreaterThan(dy, 0)
    }

    func testSideways() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 300), t(2, 200, 300)], at: 0)
        _ = e.moved([t(1, 120, 300), t(2, 220, 300)], at: 0.05)
        guard case let .scroll(dx, dy, .changed)? = e.moved([t(1, 140, 300), t(2, 240, 300)], at: 0.08).first else { return XCTFail() }
        XCTAssertGreaterThan(dx, 0); XCTAssertEqual(dy, 0)
    }

    func testAScrollThatClearlyPinchesZoomsThePicture() {
        let e = PadEngine()
        e.pinchZoomsView = true
        _ = e.began([t(1, 100, 300), t(2, 200, 300)], at: 0)
        _ = e.moved([t(1, 100, 320), t(2, 200, 320)], at: 0.05)
        XCTAssertEqual(e.moved([t(1, 70, 330), t(2, 230, 330)], at: 0.1), [.scroll(0, 0, .ended)])
        guard case let .view(f, _, _, _)? = e.moved([t(1, 60, 330), t(2, 240, 330)], at: 0.12).first else { return XCTFail() }
        XCTAssertEqual(f, 180 / 160, accuracy: 0.001)
    }

    func testNotZoomedTwoFingersStillScroll() {
        let e = PadEngine()
        e.pinchZoomsView = true
        _ = e.began([t(1, 100, 300), t(2, 200, 300)], at: 0)
        XCTAssertEqual(e.moved([t(1, 100, 320), t(2, 200, 320)], at: 0.05), [.scroll(0, 0, .began)])
    }

    func testAFingerLiftedMidPinchDoesntJump() {
        let e = PadEngine()
        e.pinchZoomsView = true
        _ = e.began([t(1, 100, 300), t(2, 200, 300)], at: 0)
        _ = e.moved([t(1, 60, 300), t(2, 240, 300)], at: 0.05)
        XCTAssertEqual(e.ended([2], at: 0.1), [])
        XCTAssertEqual(e.moved([t(1, 50, 300)], at: 0.12), [])
        _ = e.began([t(3, 300, 300)], at: 0.2)
        guard case let .view(f, _, _, _)? = e.moved([t(3, 310, 300)], at: 0.22).first else { return XCTFail() }
        XCTAssertEqual(f, 260 / 250, accuracy: 0.001)
    }

    // MARK: zoomed in, the picture is a photo under one finger

    private func zoomed() -> PadEngine {
        let e = PadEngine()
        e.pinchZoomsView = true
        e.touchMode = true
        e.panView = true
        return e
    }

    func testZoomedInOneFingerMovesThePicture() {
        let e = zoomed()
        XCTAssertEqual(e.began([t(1, 100, 100)], at: 0), [])
        XCTAssertEqual(e.moved([t(1, 112, 100)], at: 0.02), [], "past the slop: it's a move from here")
        XCTAssertEqual(e.moved([t(1, 125, 104)], at: 0.04), [.view(scale: 1, dx: 13, dy: 4, at: CGPoint(x: 125, y: 104))])
        XCTAssertEqual(e.moved([t(1, 125, 104)], at: 0.4), [.view(scale: 1, dx: 0, dy: 0, at: CGPoint(x: 125, y: 104))])
        XCTAssertEqual(e.ended([1], at: 0.6), [.viewEnd], "let go at rest: it stays; no click, no pointer")
    }

    func testAPauseWhileMovingThePictureIsStillMovingIt() {
        // a hold is the computer's press only when the finger hasn't moved yet (founder, 2026-11-11): stop a while mid-move and go
        // on, and it is one move of the picture throughout, never a press and never a selection
        let e = zoomed()
        _ = e.began([t(1, 100, 100)], at: 0)
        _ = e.moved([t(1, 112, 100)], at: 0.02)
        _ = e.moved([t(1, 140, 100)], at: 0.05)
        XCTAssertFalse(e.needsTicks)
        XCTAssertEqual(e.tick(at: 0.6), [])
        XCTAssertEqual(e.tick(at: 2), [], "resting mid-move: nothing is pressed")
        XCTAssertEqual(e.moved([t(1, 160, 120)], at: 2.1), [.view(scale: 1, dx: 20, dy: 20, at: CGPoint(x: 160, y: 120))])
        XCTAssertEqual(e.ended([1], at: 3), [.viewEnd])
    }

    func testAFlickSendsThePictureCoasting() {
        let e = zoomed()
        _ = e.began([t(1, 100, 100)], at: 0)
        _ = e.moved([t(1, 112, 100)], at: 0.01)
        _ = e.moved([t(1, 130, 100)], at: 0.02)
        _ = e.moved([t(1, 150, 100)], at: 0.03)
        let o = e.ended([1], at: 0.035)
        guard o.count == 2, o[0] == .viewEnd, case let .viewCoast(vx, vy) = o[1] else { return XCTFail("\(o)") }
        XCTAssertGreaterThan(vx, 1000)
        XCTAssertEqual(vy, 0)
    }

    func testATouchThatStopsACoastIsNoClickAndMayMoveOn() {
        let e = zoomed()
        e.viewCoasting = true
        XCTAssertEqual(e.began([t(1, 100, 100)], at: 0), [])
        XCTAssertEqual(e.ended([1], at: 0.05), [.viewEnd], "a tap would have clicked")
        e.viewCoasting = true
        _ = e.began([t(1, 100, 100)], at: 1)
        XCTAssertEqual(e.moved([t(1, 103, 100)], at: 1.01), [.view(scale: 1, dx: 3, dy: 0, at: CGPoint(x: 103, y: 100))], "no slop to cross: it has the picture")
    }

    func testZoomedInATapStillClicksThereAndAHoldStillDrags() {
        let e = zoomed()
        _ = e.began([t(1, 100, 100)], at: 0)
        XCTAssertEqual(e.ended([1], at: 0.1), [.pointAt(CGPoint(x: 100, y: 100)), .click(.left), .haptic(.tap)])
        _ = e.began([t(1, 200, 200)], at: 2)
        XCTAssertEqual(e.tick(at: 2.45), [.pointAt(CGPoint(x: 200, y: 200)), .haptic(.grab)])
        XCTAssertEqual(e.moved([t(1, 220, 200)], at: 2.5), [.button(.left, down: true)])
        XCTAssertEqual(e.moved([t(1, 240, 200)], at: 2.55), [.dragTo(CGPoint(x: 240, y: 200))])
    }

    func testASecondFingerOnAMovingPictureZoomsItAndOneLeftMovesItOn() {
        let e = zoomed()
        _ = e.began([t(1, 100, 100)], at: 0)
        _ = e.moved([t(1, 110, 100)], at: 0.02)
        _ = e.moved([t(1, 120, 100)], at: 0.04)
        XCTAssertEqual(e.began([t(2, 220, 100)], at: 0.1), [])
        // together: still moving it
        XCTAssertEqual(e.moved([t(1, 130, 100), t(2, 230, 100)], at: 0.12), [.view(scale: 1, dx: 10, dy: 0, at: CGPoint(x: 180, y: 100))])
        // apart: closer
        guard case let .view(scale, _, _, _)? = e.moved([t(1, 100, 100), t(2, 260, 100)], at: 0.14).first else { return XCTFail() }
        XCTAssertEqual(scale, 1, "the moment it becomes a pinch it starts from here")
        guard case let .view(closer, _, _, _)? = e.moved([t(1, 90, 100), t(2, 270, 100)], at: 0.16).first else { return XCTFail() }
        XCTAssertGreaterThan(closer, 1)
        XCTAssertEqual(e.ended([2], at: 0.2), [])
        XCTAssertEqual(e.moved([t(1, 95, 110)], at: 0.22), [.view(scale: 1, dx: 5, dy: 10, at: CGPoint(x: 95, y: 110))])
        XCTAssertEqual(e.ended([1], at: 0.5), [.viewEnd])
    }

    func testNotZoomedOneFingerIsStillThePointerAndTwoStillScroll() {
        let e = PadEngine()
        e.pinchZoomsView = true
        e.touchMode = true
        _ = e.began([t(1, 100, 100)], at: 0)
        _ = e.moved([t(1, 112, 100)], at: 0.02)
        guard case .move? = e.moved([t(1, 120, 100)], at: 0.04).first else { return XCTFail() }
        _ = e.ended([1], at: 0.3)
        // zoomed in, two fingers are still the computer's scroll, under them
        let z = zoomed()
        _ = z.began([t(1, 100, 100), t(2, 160, 100)], at: 1)
        XCTAssertEqual(z.moved([t(1, 100, 110), t(2, 160, 110)], at: 1.02), [.pointAt(CGPoint(x: 130, y: 100)), .scroll(0, 0, .began)])
    }

    func testThreeFingersEndAMoveOfThePicture() {
        let e = zoomed()
        _ = e.began([t(1, 100, 100)], at: 0)
        _ = e.moved([t(1, 112, 100)], at: 0.02)
        _ = e.began([t(2, 160, 100)], at: 0.03)
        XCTAssertEqual(e.began([t(3, 220, 100)], at: 0.04), [.viewEnd])
    }

    func testZoomedATwoFingerTapStillRightClicks() {
        let e = PadEngine()
        e.pinchZoomsView = true
        _ = e.began([t(1, 100, 300), t(2, 200, 300)], at: 0)
        XCTAssertEqual(e.ended([1, 2], at: 0.1), [.click(.right), .haptic(.tap)])
    }

    func testASecondFingerDoesntJumpADrag() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 100)], at: 0)
        _ = e.tick(at: 0.45)
        _ = e.moved([t(1, 100, 120)], at: 0.5)
        _ = e.began([t(2, 300, 120)], at: 0.55)
        guard case let .move(x, _)? = e.moved([t(1, 101, 120), t(2, 301, 120)], at: 0.6).first else { return XCTFail() }
        XCTAssertLessThan(abs(x), 6)
        XCTAssertEqual(e.ended([2], at: 0.65), [])
        XCTAssertEqual(e.moved([t(1, 101, 120)], at: 0.7), [], "no jump back when it lifts")
    }

    func testUnevenFingersScrollingDontZoom() {
        let e = PadEngine()
        e.pinchZoomsView = true
        _ = e.began([t(1, 100, 300), t(2, 200, 300)], at: 0)
        _ = e.moved([t(1, 110, 310), t(2, 212, 306)], at: 0.05)
        for i in 1...6 {
            let y = 310 + CGFloat(i) * 12
            guard case .scroll? = e.moved([t(1, 110, y), t(2, 212 + CGFloat(i % 2) * 6, y + 3)], at: 0.05 + Double(i) * 0.02).first else { return XCTFail() }
        }
    }

    func testFingersClearlyPinchingWhileZoomedDoZoom() {
        let e = PadEngine()
        e.pinchZoomsView = true
        _ = e.began([t(1, 100, 300), t(2, 200, 300)], at: 0)
        _ = e.moved([t(1, 95, 300), t(2, 205, 300)], at: 0.05)
        _ = e.moved([t(1, 85, 300), t(2, 215, 300)], at: 0.1)      // past the line: nothing jumps
        guard case let .view(f, _, _, _)? = e.moved([t(1, 75, 300), t(2, 225, 300)], at: 0.15).first else { return XCTFail() }
        XCTAssertEqual(f, 150 / 130, accuracy: 0.001)
    }

    func testWithTouchModeATapLandsUnderTheFinger() {
        let e = PadEngine()
        e.touchMode = true
        _ = e.began([t(1, 100, 200)], at: 0)
        XCTAssertEqual(e.ended([1], at: 0.08), [.pointAt(CGPoint(x: 100, y: 200)), .click(.left), .haptic(.tap)])
        _ = e.began([t(1, 102, 203)], at: 0.2)
        XCTAssertEqual(e.ended([1], at: 0.26), [.click(.left), .haptic(.tap)], "the second of a double click stays put")
    }

    func testWithTouchModeMovingAFingerIsStillThePointer() {
        let e = PadEngine()
        e.touchMode = true
        _ = e.began([t(1, 100, 200)], at: 0)
        _ = e.moved([t(1, 112, 200)], at: 0.05)
        guard case .move? = e.moved([t(1, 120, 200)], at: 0.07).first else { return XCTFail() }
        XCTAssertEqual(e.ended([1], at: 0.2), [])
    }

    func testWithTouchModeADragFollowsTheFinger() {
        let e = PadEngine()
        e.touchMode = true
        _ = e.began([t(1, 100, 200)], at: 0)
        XCTAssertEqual(e.tick(at: 0.45), [.pointAt(CGPoint(x: 100, y: 200)), .haptic(.grab)])
        XCTAssertEqual(e.moved([t(1, 100, 220)], at: 0.5), [.button(.left, down: true)])
        XCTAssertEqual(e.moved([t(1, 130, 260)], at: 0.55), [.dragTo(CGPoint(x: 130, y: 260))])
        _ = e.began([t(2, 300, 300)], at: 0.6)
        XCTAssertEqual(e.moved([t(1, 135, 262), t(2, 310, 300)], at: 0.65), [.dragTo(CGPoint(x: 135, y: 262))], "the finger that started it")
        _ = e.ended([2], at: 0.7)
        XCTAssertEqual(e.ended([1], at: 0.75), [.button(.left, down: false), .haptic(.release)], "up at once: nothing to wait for")
    }

    func testWithTouchModeHoldAndLiftRightClicksThere() {
        let e = PadEngine()
        e.touchMode = true
        _ = e.began([t(1, 100, 200)], at: 0)
        _ = e.tick(at: 0.45)
        XCTAssertEqual(e.ended([1], at: 0.6), [.click(.right), .haptic(.tap)])
    }

    func testCancelLetsGoOfADrag() {
        let e = PadEngine()
        _ = e.began([t(1, 100, 100)], at: 0)
        _ = e.ended([1], at: 0.08)
        _ = e.began([t(1, 100, 100)], at: 0.2)
        _ = e.moved([t(1, 120, 100)], at: 0.25)
        XCTAssertEqual(e.cancel(), [.button(.left, down: false)])
    }
}

final class DeckTests: XCTestCase {
    func testStandardDeckFits() {
        let d = Deck.standard
        XCTAssertEqual(d.dock.count, Deck.dockCount)
        XCTAssertLessThanOrEqual(d.sections.count, Deck.maxSections)
        XCTAssertLessThanOrEqual(d.sections[0].slots.count, Deck.columns * PadLayout.visibleRows, "everything for every day, on one screen")
        for s in d.sections {
            let cells = s.slots.reduce(0) { $0 + ($1.span ?? 1) }
            XCTAssertLessThanOrEqual(cells, s.columns * PadLayout.visibleRows, "\(s.name) fits a page, nothing to scroll for")
        }
        let held = Set(d.dock.compactMap { s -> RemoteModifiers? in if case let .sticky(m) = s.action { m } else { nil } })
        XCTAssertEqual(held, [.command, .option, .control, .shift], "all four, side by side")
        XCTAssertTrue(d.dock.contains { if case let .chord(c, _) = $0.action { c.key == "Escape" } else { false } }, "Esc wherever the list is")
    }

    func testEveryFaceIsAnIconThatExistsOrFits() {
        let all = Deck.standard.dock + Deck.standard.sections.flatMap(\.slots) + Deck.catalogue.flatMap(\.slots)
        for s in all {
            if s.face.hasPrefix("sf:") { XCTAssertNotNil(UIImage(systemName: String(s.face.dropFirst(3))), s.face) }
            if s.face.hasPrefix("mark:") { XCTAssertNotNil(KeyMarks.image(String(s.face.dropFirst(5))), s.face) }
            XCTAssertFalse(s.face.isEmpty, s.title)
        }
        for n in Deck.icons { XCTAssertNotNil(UIImage(systemName: n), n) }
    }

    func testAKeyShowsWhatsPressedNotWhatItsFor() {
        let copy = Deck.standard.sections[0].slots[0]
        XCTAssertEqual(copy.face, "sf:doc.on.doc")
        XCTAssertEqual(copy.detail, "⌘C")
        XCTAssertEqual(copy.title, String(localized: "Copy"), "lists still say")
    }

    func testControlTabBothWays() {
        let chords = Deck.standard.sections[0].slots.compactMap { s -> RemoteChord? in if case let .chord(c, true) = s.action { c } else { nil } }
        XCTAssertTrue(chords.contains(RemoteChord(.control, "Tab")))
        XCTAssertTrue(chords.contains(RemoteChord([.control, .shift], "Tab")))
    }

    func testTheWholeKeyboardIsThere() {
        let names = (Deck.standard.dock + Deck.standard.sections.flatMap(\.slots)).compactMap { s -> String? in
            if case let .chord(c, _) = s.action, c.mods.isEmpty { c.key } else { nil }
        }
        for k in ["A", "Z", "0", "9", "F12", "Space", "/"] { XCTAssertTrue(names.contains(k), k) }
        let letters = Deck.standard.sections.first { $0.columns == 10 }!
        XCTAssertEqual(letters.slots.reduce(0) { $0 + ($1.span ?? 1) }, 40, "whole rows, as on a keyboard")
    }

    func testNoKeyTwice() {
        var seen: [KeyAction: String] = [:]
        for s in Deck.standard.dock + Deck.standard.sections.flatMap(\.slots) {
            XCTAssertNil(seen[s.action], "\(s.title) is there twice")
            seen[s.action] = s.title
        }
    }

    func testPagesAsTheyShippedComeUpToDate() throws {
        defer { ["deck.v8", "deck.v9"].forEach { UserDefaults.standard.removeObject(forKey: $0) } }
        var old = Deck.standard
        old.sections[1].slots = "QWERTYUIOPASDFGHJKL;ZXCVBNM,./".map { KeySlot(.chord(RemoteChord([], String($0)), cycle: false)) }
            + [KeySlot(.chord(RemoteChord([], "Space"), cycle: false), glyph: "Space"), KeySlot(.chord(RemoteChord([], "-"), cycle: false)),
               KeySlot(.chord(RemoteChord([], "="), cycle: false)), KeySlot(.chord(RemoteChord([], "'"), cycle: false))]
        old.sections[0].slots.swapAt(0, 1)
        UserDefaults.standard.removeObject(forKey: "deck.v9")
        UserDefaults.standard.set(try JSONEncoder().encode(old), forKey: "deck.v8")
        let d = Deck.load()
        XCTAssertEqual(d.sections[1].slots.map(\.action), Deck.standard.sections[1].slots.map(\.action), "no space bar on 字母 any more")
        XCTAssertEqual(d.sections[0].slots.map(\.id), old.sections[0].slots.map(\.id), "and the owner's own page kept")
    }

    func testMovingKeys() {
        var d = Deck.standard
        let a = d.sections[0].slots[0], b = d.sections[0].slots[3]
        d.move(a.id, onto: b.id)
        XCTAssertEqual(d.sections[0].slots[3].id, a.id)
        let esc = d.dock[0], one = d.sections[0].slots[1]
        d.move(one.id, onto: esc.id)
        XCTAssertEqual(d.dock[0].id, one.id)
        XCTAssertEqual(d.dock.count, Deck.dockCount)
        XCTAssertEqual(d.sections[0].slots[1].id, esc.id, "the dock swaps")
        let far = d.sections[1].slots[0]
        let count = d.sections[0].slots.count
        d.move(far.id, onto: d.sections[0].slots[2].id)
        XCTAssertEqual(d.sections[0].slots.count, count + 1, "across sections")
    }

    func testRoundTrips() throws {
        let d = Deck.standard
        XCTAssertEqual(try JSONDecoder().decode(Deck.self, from: JSONEncoder().encode(d)), d)
    }

    func testEveryChordIsAKeyTheMacKnows() {
        for (_, slots) in Deck.catalogue {
            for s in slots {
                if case let .chord(c, _) = s.action { XCTAssertNotNil(RemoteKey.named(c.key), c.key) }
            }
        }
    }
}

final class DeckMigrationTests: XCTestCase {
    override func tearDown() {
        ["deck.v7", "deck.v8", "deck.v9", "deck.windows.v1", "deck.linux.v1"].forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    func testKeysSetUpBeforeTheSpaceBarAreKept() throws {
        var old = Deck.standard
        old.dockOrder = nil
        old.dock.remove(at: 6)                      // as it was: eight, no space bar
        old.sections[0].slots.swapAt(0, 1)           // and changed by its owner
        ["deck.v8", "deck.v9"].forEach { UserDefaults.standard.removeObject(forKey: $0) }
        UserDefaults.standard.set(try JSONEncoder().encode(old), forKey: "deck.v7")
        let d = Deck.load()
        XCTAssertEqual(d.dock.count, Deck.dockCount)
        XCTAssertEqual(d.dock.map(\.action), Deck.standard.dock.map(\.action), "an untouched dock: the space bar, then as it ships now")
        XCTAssertEqual(d.sections[0].slots.map(\.id), old.sections[0].slots.map(\.id), "the owner's keys, where they were")
    }

    func testACustomDockStillGetsTheSpaceBar() throws {
        var old = Deck.standard
        old.dockOrder = nil
        old.dock.remove(at: 6)
        old.dock[1] = old.sections[0].slots[0]       // ⌥ swapped for ⌘C
        ["deck.v8", "deck.v9"].forEach { UserDefaults.standard.removeObject(forKey: $0) }
        UserDefaults.standard.set(try JSONEncoder().encode(old), forKey: "deck.v7")
        XCTAssertEqual(Deck.load().dock.last?.action, Deck.spaceBar.action)
    }

    func testASpaceAlreadyInTheDockIsntDoubled() throws {
        var old = Deck.standard
        old.dockOrder = nil
        old.dock.remove(at: 6)
        old.dock[4] = Deck.spaceBar                  // in place of ⇥
        ["deck.v8", "deck.v9"].forEach { UserDefaults.standard.removeObject(forKey: $0) }
        UserDefaults.standard.set(try JSONEncoder().encode(old), forKey: "deck.v7")
        let d = Deck.load()
        XCTAssertEqual(d.dock.filter { $0.action == Deck.spaceBar.action }.count, 1)
        XCTAssertEqual(d.dock.count, Deck.dockCount)
    }

    private let keys: [RemoteHost: String] = [.mac: "deck.v9", .windows: "deck.windows.v1", .linux: "deck.linux.v1"]

    /// As a version before 2026-12-10 saved it: without the dock's order.
    private func saveAsBefore(_ d: Deck, for h: RemoteHost) throws {
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(d)) as? [String: Any])
        o["dockOrder"] = nil
        UserDefaults.standard.set(try JSONSerialization.data(withJSONObject: o), forKey: try XCTUnwrap(keys[h]))
    }

    /// Space before esc, as it was until 2026-12-10.
    private func before(_ h: RemoteHost) -> Deck {
        var d = Deck.standard(for: h)
        d.dock.swapAt(5, 6)
        return d
    }

    /// Put back by hand on the version that changed it, the old order is the owner's, though it's one that shipped.
    func testTheOldOrderPutBackByHandStays() throws {
        for h in RemoteHost.allCases {
            try saveAsBefore(before(h), for: h)
            var d = Deck.load(for: h)
            XCTAssertEqual(d.dock.map(\.action), Deck.standard(for: h).dock.map(\.action), "\(h): an untouched dock takes the new order")
            d.move(d.dock[6].id, onto: d.dock[5].id)
            d.save(for: h)
            for start in 1...2 { XCTAssertEqual(Deck.load(for: h).dock.map(\.action), before(h).dock.map(\.action), "\(h): start \(start)") }
        }
    }

    /// An earlier version of the app reads a deck saved by this one, and one it saved over is brought up to date again, its owner's keys kept.
    func testAnEarlierVersionReadsItAndCanSaveOverIt() throws {
        struct Earlier: Codable { var dock: [KeySlot]; var sections: [KeySection] }
        for h in RemoteHost.allCases {
            var d = Deck.standard(for: h)
            d.dock.swapAt(0, 1)
            d.save(for: h)
            let key = try XCTUnwrap(keys[h]), saved = try XCTUnwrap(UserDefaults.standard.data(forKey: key))
            XCTAssertTrue(String(decoding: saved, as: UTF8.self).contains("\"dockOrder\":2"), "\(h)")
            let e = try JSONDecoder().decode(Earlier.self, from: saved)
            XCTAssertEqual(e.dock, d.dock, "\(h)")
            UserDefaults.standard.set(try JSONEncoder().encode(e), forKey: key)
            XCTAssertEqual(Deck.load(for: h), d, "\(h)")
        }
    }

    /// An iPad's dock, space first as it ships there, is saved with the order too and stays.
    func testAnIPadsDockStays() throws {
        Deck.onTablet = true
        defer { Deck.onTablet = false }
        for h in RemoteHost.allCases {
            let was = Deck.standard(for: h)
            try saveAsBefore(was, for: h)
            for start in 1...2 { XCTAssertEqual(Deck.load(for: h), was, "\(h): start \(start)") }
        }
    }

    /// The same for a page: Find Pointer taken off it stays off.
    func testAKeyTakenOffAPageStaysOff() {
        for h in RemoteHost.allCases where h != .windows {
            var d = Deck.standard(for: h)
            d.sections[3].slots.removeAll { $0.action == Deck.findPointer.action }
            d.save(for: h)
            XCTAssertEqual(Deck.load(for: h).sections[3].slots.map(\.action), d.sections[3].slots.map(\.action), "\(h)")
        }
    }
}

final class LayoutTests: XCTestCase {
    private let portrait = CGSize(width: 402, height: 874), wide = CGSize(width: 874, height: 402)
    private let max = CGSize(width: 956, height: 440)
    private let tall = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0), side = UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)

    private func noOverlaps(_ r: [CGRect], line: UInt = #line) {
        for (i, a) in r.enumerated() { for b in r[(i + 1)...] { XCTAssertFalse(a.intersects(b), "\(a) \(b)", line: line) } }
    }

    /// The talk key is the biggest key on the pad, whichever way up and for either hand. The arrow key is four keys in one, and bigger.
    func testTheTalkKeyIsTheBiggest() {
        for lefty in [false, true] {
            for showing in [false, true] {
                for w in stride(from: CGFloat(320), through: 440, by: 1) {
                    let p = PadLayout(size: CGSize(width: w, height: w < 375 ? 568 : 874), safe: tall, lefty: lefty, showing: showing)
                    XCTAssertEqual(p.dock.count, 9, "space among them")
                    for k in p.dock {
                        XCTAssertGreaterThan(p.talk.width, k.width, "\(w)")
                        XCTAssertGreaterThanOrEqual(k.width, 41.9, "\(w): the rest can still be hit")
                    }
                    XCTAssertGreaterThan(p.talk.width, p.keySize.width + 4, "\(w): it shows, right under them")
                    XCTAssertGreaterThanOrEqual(p.talk.height, p.keySize.height * 2, "\(w)")
                    // under the computer keyboard the dock is one row
                    let b = PadLayout(size: CGSize(width: w, height: w < 375 ? 568 : 874), safe: tall, lefty: lefty, showing: showing, board: true)
                    for k in b.dock { XCTAssertGreaterThan(b.talk.width, k.width * 1.5, "\(w)") }
                    XCTAssertGreaterThan(b.talk.width, b.keySize.width + 4, "\(w)")
                    XCTAssertGreaterThanOrEqual(b.dock[0].width, w < 375 ? 22.9 : 27, "\(w)")
                }
                // on its side: as much of the screen as any key
                for size in [CGSize(width: 667, height: 375), CGSize(width: 844, height: 390), CGSize(width: 874, height: 402), CGSize(width: 956, height: 440)] {
                    let island = size.width > 700 ? UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62) : .zero
                    let p = PadLayout(size: size, safe: island, lefty: lefty, showing: showing)
                    let talk = p.talk.width * p.talk.height
                    for k in p.dock + [p.appsKey, CGRect(origin: .zero, size: p.keySize)] { XCTAssertGreaterThanOrEqual(talk, k.width * k.height - 0.5, "\(size)") }
                    for k in [p.appsKey, p.dock[PadLayout.thumbSlots.enter]] { XCTAssertGreaterThanOrEqual(k.height, 36, "\(size): the column's others") }
                }
            }
        }
    }

    func testPortrait() {
        let l = PadLayout(size: portrait, safe: tall, lefty: false)
        XCTAssertFalse(l.landscape)
        XCTAssertEqual(l.dock.count, Deck.dockCount)
        XCTAssertEqual(l.list.height, l.keySize.height * 4 + PadLayout.gap * 3, accuracy: 1, "four whole rows")
        XCTAssertEqual(l.drawer.height, 357, accuracy: 0.5, "a keyboard, not a wall of keys")
        XCTAssertGreaterThanOrEqual(l.arrowKey.height, 44, "room for up and down")
        XCTAssertEqual(l.dock[PadLayout.thumbSlots.esc].minX, l.drawer.minX, accuracy: 0.5, "esc in the outer corner, found without looking")
        XCTAssertGreaterThan(l.keySize.width, 56, "easy to hit without looking")
        XCTAssertLessThan(l.pad.maxY, l.drawer.minY + 1)
        XCTAssertEqual(l.talk.maxX, l.drawer.maxX, accuracy: 1, "the talk key by the thumb")
        XCTAssertEqual(l.dock[PadLayout.thumbSlots.enter].maxX + PadLayout.gap, l.talk.minX, accuracy: 0.5, "return right by it")
        XCTAssertEqual(l.settingsButton.minX, l.drawer.minX, accuracy: 1, "settings first")
        noOverlaps(l.dock + [l.talk, l.arrowKey, l.keyboardButton, l.screenButton, l.transferButton, l.findButton, l.settingsButton, l.strip, l.list])
        XCTAssertGreaterThanOrEqual(l.strip.width / 4, 34, "room for four tabs (38 before Transfer joined the row, 2026-11-26)")

        let m = PadLayout(size: portrait, safe: tall, lefty: true)
        XCTAssertEqual(m.talk.minX, m.drawer.minX, accuracy: 1)
        XCTAssertEqual(m.settingsButton.minX, m.drawer.minX, accuracy: 1, "settings first either way")
        XCTAssertGreaterThan(m.arrowKey.minX, m.drawer.minX + 36, "room for a slide to the left")
        noOverlaps(m.dock + [m.talk, m.arrowKey, m.keyboardButton, m.screenButton, m.transferButton, m.findButton, m.settingsButton, m.strip, m.list])
    }

    /// The Mac's screen across a phone held upright: the keys as they are without it, and the picture in the middle of the rest.
    func testPortraitWithThePicture() {
        let off = PadLayout(size: portrait, safe: tall, lefty: false, aspect: 1.6)
        let on = PadLayout(size: portrait, safe: tall, lefty: false, aspect: 1.6, showing: true)
        let picture = on.pad.width / 1.6
        XCTAssertEqual(on.pad, off.pad)
        XCTAssertEqual(on.stageAlignY, 0.5, "the rest split above and below the picture")
        XCTAssertEqual(off.stageAlignY, 1)
        XCTAssertGreaterThanOrEqual(on.pad.height, picture - 1, "the whole picture still fits")
        XCTAssertEqual(on.dock, off.dock, "the keys stay where they are")
        XCTAssertEqual(on.talk, off.talk)
        XCTAssertEqual(on.keySize, off.keySize)
        XCTAssertEqual(on.list.height, on.keySize.height * 4 + PadLayout.gap * 3, accuracy: 1, "still four rows")
        XCTAssertLessThan(on.pad.maxY, on.drawer.minY + 1)
        noOverlaps(on.dock + [on.talk, on.arrowKey, on.keyboardButton, on.screenButton, on.transferButton, on.findButton, on.settingsButton, on.strip, on.list])
        // a screen as tall as the phone's pad: nothing to give
        let upright = PadLayout(size: portrait, safe: tall, lefty: false, aspect: 0.5, showing: true)
        XCTAssertEqual(upright.keySize.height, off.keySize.height)
        XCTAssertEqual(upright.pad, off.pad)
        XCTAssertEqual(upright.stageAlignY, 0.5)
    }

    /// The founder, 2026-11-27: the tabs stood far apart while the icons by the arrow key touched. Now the icons stand about as far
    /// apart as the tabs, and Find Pointer is a key on 更多.
    func testPortraitTopRowSharesItsRoom() {
        for w: CGFloat in [375, 402, 440] {
            for lefty in [false, true] {
                let l = PadLayout(size: CGSize(width: w, height: 874), safe: tall, lefty: lefty)
                XCTAssertTrue(l.findButton.isEmpty, "\(w)")
                let icons = [l.transferButton, l.screenButton, l.keyboardButton]
                noOverlaps(icons + [l.strip, l.settingsButton, l.arrowKey])
                for b in icons { XCTAssertEqual(b.width, icons[0].width, "\(w)"); XCTAssertEqual(b.minY, l.strip.minY, "\(w)") }
                // the screen's lit patch is 40 pt: at most 2 pt into a neighbour's cell, whose glyph sits well inside it
                if w >= 402 { XCTAssertGreaterThanOrEqual(icons[0].width, 36, "\(w)") }
                // each tab's share of the strip, against an icon's
                XCTAssertLessThan(l.strip.width / 4, icons[0].width * 1.5, "\(w): tabs not spread far wider than the icons")
                XCTAssertGreaterThanOrEqual(l.strip.width / 4, 34, "\(w): room for each tab")
            }
        }
    }

    /// A slide comes to rest on any row (founder, 2026-11-27: half 常用, half 字母), never half a key, and the end is a row too.
    func testTheListRestsOnAnyRow() {
        let list = KeyList(frame: CGRect(x: 0, y: 0, width: 402, height: 4 * 48 + 3 * 6))
        list.show(Deck.standard(for: .mac).sections)
        list.arrange(key: CGSize(width: 62, height: 48), gap: 6)
        let row: CGFloat = 54, limit = list.contentSize.height - list.bounds.height
        XCTAssertEqual(limit.truncatingRemainder(dividingBy: row), 0, accuracy: 0.5, "the end shows whole rows")
        for aim: CGFloat in [2 * row + 10, 5 * row - 20, limit - 10] {
            var t = CGPoint(x: 0, y: aim)
            list.scrollViewWillEndDragging(list, withVelocity: .zero, targetContentOffset: &t)
            XCTAssertEqual(t.y.truncatingRemainder(dividingBy: row), 0, accuracy: 0.5, "\(aim)")
            XCTAssertLessThanOrEqual(abs(t.y - aim), row / 2 + 0.5, "the nearest row, not the next page")
        }
    }

    func testLandscapeTheIslandsEndHoldsTheControlsAndTheOtherTheThumbsKeys() {
        for size in [max, wide] {
            for islandLeft in [true, false] {
                let l = PadLayout(size: size, safe: side, lefty: false, islandLeft: islandLeft)
                XCTAssertTrue(l.landscape)
                let island = CGRect(x: islandLeft ? 8 : size.width - 54, y: size.height / 2 - 66, width: 46, height: 132)
                for b in [l.settingsButton, l.findButton, l.transferButton, l.screenButton, l.keyboardButton] {
                    XCTAssertFalse(b.intersects(island), "clear of the island")
                    XCTAssertEqual(b.midX, islandLeft ? 31 : size.width - 31, accuracy: 1, "in the black edge")
                }
                let t = PadLayout.thumbSlots
                let stay = [l.drawerButton, l.appsKey, l.dock[t.esc], l.arrowKey, l.dock[t.delete], l.dock[t.enter], l.talk]
                noOverlaps(stay)
                for r in stay {
                    XCTAssertEqual(r.midX, l.talk.midX, accuracy: 0.5, "one column")
                    XCTAssertEqual(islandLeft ? size.width - r.maxX : r.minX, 12, accuracy: 1, "at the far end")
                    XCTAssertGreaterThanOrEqual(r.minY, 18)
                    XCTAssertLessThanOrEqual(r.maxY, size.height - 18, "clear of the round corners")
                    XCTAssertGreaterThanOrEqual(islandLeft ? size.width - r.maxX : r.minX, 12)
                }
                XCTAssertGreaterThanOrEqual(l.dock[t.delete].height, 44, "keys a thumb can hit")
                XCTAssertGreaterThan(l.talk.height, l.dock[t.enter].height, "the talk key a little taller")
                XCTAssertLessThanOrEqual(l.talk.height, l.dock[t.enter].height + 12, "but not a tower")
                // esc and ↩ never side by side: one stops an agent, the other sends a half-written prompt
                XCTAssertGreaterThan(l.dock[t.enter].minY - l.dock[t.esc].maxY, l.dock[t.esc].height, "something between esc and return")
                XCTAssertGreaterThan(l.drawer.height, size.height - 90, "the keys use the height")
                XCTAssertLessThanOrEqual(l.keySize.height, l.keySize.width * 1.25 + 1, "but stay key-shaped")
            }
        }
    }

    func testLandscapeTheRestOfTheKeysComeAndGo() {
        for size in [max, wide] {
            for islandLeft in [true, false] {
                let open = PadLayout(size: size, safe: side, lefty: false, islandLeft: islandLeft, drawerOpen: true)
                XCTAssertFalse(open.pad.intersects(open.drawer), "beside the keys")
                XCTAssertGreaterThan(open.pad.width / open.pad.height, 0.95, "and still a picture")
                let rest = (0..<Deck.dockCount).filter { !PadLayout.staysOut($0) }
                noOverlaps(rest.map { open.dock[$0] } + [open.strip, open.list])
                for i in rest { XCTAssertTrue(open.drawer.insetBy(dx: -1, dy: -1).contains(open.dock[i]), "in the keys") }
                let shut = PadLayout(size: size, safe: side, lefty: false, islandLeft: islandLeft, drawerOpen: false)
                XCTAssertGreaterThan(shut.pad.width, open.pad.width + 300)
                XCTAssertGreaterThanOrEqual(shut.pad.width / shut.pad.height, 16.0 / 10, "a whole 16:10 screen at full height")
                XCTAssertFalse(shut.pad.intersects(shut.talk))
                XCTAssertFalse(shut.pad.intersects(shut.settingsButton))
                XCTAssertEqual(open.talk, shut.talk, "what stays doesn't move")
                XCTAssertEqual(open.arrowKey, shut.arrowKey)
            }
        }
    }

    func testAPhoneWithNoIslandStillFits() {
        let s = CGSize(width: 667, height: 375)
        let l = PadLayout(size: s, safe: .zero, lefty: false, drawerOpen: true)
        XCTAssertGreaterThanOrEqual(l.dock[PadLayout.thumbSlots.delete].height, 43, "the thumb's column too")
        XCTAssertGreaterThan(l.pad.width, 150)
        XCTAssertGreaterThanOrEqual(l.keySize.width, 30)
        XCTAssertGreaterThanOrEqual(l.keySize.height, 44)
        XCTAssertLessThanOrEqual(l.drawer.maxY, s.height)
    }

    func testSmallestPhone() {
        let l = PadLayout(size: CGSize(width: 375, height: 667), safe: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0), lefty: false)
        XCTAssertGreaterThan(l.pad.height, 270, "318 before the dock had two rows (2026-12-10)")
        XCTAssertGreaterThan(l.strip.width / 4, 31, "35 before Transfer joined the row (2026-11-26)")
    }
}

final class ScreenPlanTests: XCTestCase {
    private let native = CGSize(width: 1320, height: 2868)
    private func plan(_ q: ScreenQuality, _ r: Link.Route, cellular: Bool = false, lowData: Bool = false) -> ScreenPlan {
        ScreenPlan(q, route: r, cellular: cellular, lowData: lowData, native: native)
    }

    func testAutoSpendsWhereItsFree() {
        XCTAssertEqual(plan(.auto, .local).bitrate, 12_000_000)
        XCTAssertEqual(plan(.auto, .local).width, 2868)
        XCTAssertEqual(plan(.auto, .local).fps, 60)
        XCTAssertLessThan(plan(.auto, .local, cellular: true).bitrate, 12_000_000, "a public address on mobile data isn't home")
        XCTAssertLessThan(plan(.auto, .relay, cellular: true).bitrate, plan(.auto, .relay).bitrate, "mobile data costs money")
        XCTAssertLessThan(plan(.auto, .relay, cellular: true, lowData: true).bitrate, plan(.auto, .relay, cellular: true).bitrate, "and the user said so")
    }

    func testAtHomeFramesComeAtThePanelsRate() {
        let pro = ScreenPlan(.auto, route: .local, cellular: false, lowData: false, native: native, panel: 120)
        XCTAssertEqual(pro.fps, 120, "ProMotion")
        XCTAssertEqual(pro.bitrate, 12_000_000, "no more data for it")
        XCTAssertEqual(ScreenPlan(.auto, route: .relay, cellular: false, lowData: false, native: native, panel: 120).fps, 30, "away, motion is what gives")
        XCTAssertEqual(ScreenPlan(.auto, route: .local, cellular: false, lowData: false, native: native, panel: 240).fps, 120)
    }

    func testAwayOnWiFiABigScreenGetsItsOwnPixels() {
        // an iPad 13": 1800 across was the picture stretched half as wide again
        let pad = CGSize(width: 2064, height: 2752)
        let away = ScreenPlan(.auto, route: .relay, cellular: false, lowData: false, native: pad, scale: 2)
        XCTAssertEqual([away.width, away.height, away.bitrate, away.fps], [2752, 1680, 8_000_000, 30])
        // an iPad mini: fewer pixels, less to send
        let mini = ScreenPlan(.auto, route: .direct, cellular: false, lowData: false, native: CGSize(width: 1488, height: 2266), scale: 2)
        XCTAssertEqual([mini.width, mini.height], [2266, 1384])
        XCTAssertEqual(mini.bitrate, Int(Double(2266 * 1384) / (1800 * 1100) * 4_000_000))
        // a phone is already two pixels a point at 1800, whatever its panel has
        let phone = ScreenPlan(.auto, route: .relay, cellular: false, lowData: false, native: native, scale: 3)
        XCTAssertEqual([phone.width, phone.height, phone.bitrate], [1800, 1100, 4_000_000])
        // data the user pays for, and a choice of less, stay as they were
        XCTAssertEqual(ScreenPlan(.auto, route: .relay, cellular: true, lowData: false, native: pad, scale: 2).width, 1440)
        XCTAssertEqual(ScreenPlan(.balanced, route: .relay, cellular: false, lowData: false, native: pad, scale: 2).width, 1800)
        // a stage smaller than the screen (a window, Split View) asks for no more than it shows
        XCTAssertEqual(ScreenPlan(.auto, route: .relay, cellular: false, lowData: false, native: CGSize(width: 1400, height: 900), scale: 2).width, 1400)
    }

    func testAChoiceIsKept() {
        XCTAssertEqual(plan(.saver, .local).bitrate, 1_000_000, "even at home")
        XCTAssertEqual(plan(.sharp, .relay, cellular: true).width, 2868)
        XCTAssertGreaterThan(plan(.sharp, .relay, cellular: true).bitrate, plan(.balanced, .relay).bitrate)
        for q in ScreenQuality.allCases {
            for r in [Link.Route.local, .relay, .direct] {
                let p = plan(q, r)
                XCTAssertEqual(p.width % 2 + p.height % 2, 0)
                XCTAssertLessThanOrEqual(p.width, 2868)
            }
        }
    }
}

final class ViewPortTests: XCTestCase {
    private func close(_ a: CGRect, _ b: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] { XCTAssertEqual(x, y, accuracy: 0.0001, file: file, line: line) }
    }

    func testThePointBetweenTheFingersStaysPut() {
        var p = ViewPort()
        p.change(scale: 2, move: .zero, anchor: CGPoint(x: 0.25, y: 0.5))
        close(p.rect, CGRect(x: 0.125, y: 0.25, width: 0.5, height: 0.5))
        p.change(scale: 2, move: .zero, anchor: CGPoint(x: 0.5, y: 0.5))
        close(p.rect, CGRect(x: 0.25, y: 0.375, width: 0.25, height: 0.25))
    }

    func testAMoveStopsAtTheEdge() {
        var p = ViewPort()
        p.change(scale: 2, move: .zero, anchor: CGPoint(x: 0.5, y: 0.5))
        p.change(scale: 1, move: CGPoint(x: 0.25, y: 0), anchor: .zero)     // the picture goes right: the view goes left
        close(p.rect, CGRect(x: 0.125, y: 0.25, width: 0.5, height: 0.5))
        p.change(scale: 1, move: CGPoint(x: 5, y: -5), anchor: .zero)
        close(p.rect, CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5))
    }

    func testAPinchOutStretchesThenSpringsBack() {
        var p = ViewPort()
        p.change(scale: 0.5, move: .zero, anchor: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(p.zoom, ViewPort.stretch)
        close(p.rect, CGRect(x: -0.125, y: -0.125, width: 1.25, height: 1.25))
        p.settle()
        XCTAssertEqual(p.zoom, 1)
        close(p.rect, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testOnATallerStageThePictureSitsAtTheBottomAndFillsItAsItZooms() {
        var p = ViewPort()
        p.reshape(0.5, alignY: 1)       // twice the picture's height
        close(p.rect, CGRect(x: 0, y: -1, width: 1, height: 2))
        XCTAssertEqual(p.crop, .whole)
        p.change(scale: 2, move: .zero, anchor: CGPoint(x: 0.5, y: 0.75))
        close(p.rect, CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(p.crop, .whole, "all of the height is in view: the picture must be whole top to bottom")
        p.change(scale: 2, move: .zero, anchor: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(Double(p.crop.w), 0.5, accuracy: 0.0001, "the screen's shape, around a taller view")
        XCTAssertEqual(Double(p.crop.h), 0.5, accuracy: 0.0001)
    }

    func testATallStageMovesAroundBothWays() {
        var p = ViewPort()
        p.reshape(0.5, alignY: 1)
        p.change(scale: 4, move: .zero, anchor: CGPoint(x: 0.5, y: 0.75))
        let was = p.rect
        p.change(scale: 1, move: CGPoint(x: 0.1, y: 0.1), anchor: .zero)
        XCTAssertLessThan(p.rect.minX, was.minX)
        XCTAssertLessThan(p.rect.minY, was.minY)
    }

    func testNotQuiteZoomedIsTheWholeScreen() {
        var p = ViewPort()
        p.change(scale: 1.05, move: .zero, anchor: .zero)
        p.settle()
        XCTAssertTrue(p.isWhole)
        XCTAssertEqual(p.crop, .whole)
    }

    func testThePointerPushesTheView() {
        var p = ViewPort()
        p.change(scale: 2, move: .zero, anchor: CGPoint(x: 0.5, y: 0.5))
        XCTAssertFalse(p.follow(CGPoint(x: 0.5, y: 0.5)))
        XCTAssertTrue(p.follow(CGPoint(x: 0.76, y: 0.5)))
        XCTAssertEqual(p.rect.maxX, 0.82, accuracy: 0.001)
    }

    func testAMovingViewAsksForWhereItWillBe() {
        var p = ViewPort()
        p.change(scale: 4, move: .zero, anchor: CGPoint(x: 0.5, y: 0.5))
        let here = p.crop
        XCTAssertEqual(p.crop(ahead: .zero), here)
        let on = p.crop(ahead: CGPoint(x: 0.03, y: 0))
        XCTAssertEqual(Double(on.x - here.x), 0.03, accuracy: 0.0001)
        XCTAssertEqual(on.y, here.y)
        XCTAssertEqual(on.w, here.w, "the same size: only where")
        // a guess past a quarter of what's in view is a guess: no further
        XCTAssertEqual(Double(p.crop(ahead: CGPoint(x: 0.5, y: -0.5)).x - here.x), 0.25 / 4, accuracy: 0.0001)
        XCTAssertEqual(Double(here.y - p.crop(ahead: CGPoint(x: 0.5, y: -0.5)).y), 0.25 / 4, accuracy: 0.0001)
        // nor past the screen's edge
        p.change(scale: 1, move: CGPoint(x: -4, y: 0), anchor: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(Double(p.crop(ahead: CGPoint(x: 0.1, y: 0)).x), 0.75, accuracy: 0.0001)
        XCTAssertEqual(ViewPort().crop(ahead: CGPoint(x: 0.1, y: 0)), .whole)
    }

    func testNoFurtherThanEight() {
        var p = ViewPort()
        p.change(scale: 100, move: .zero, anchor: .zero)
        XCTAssertEqual(p.zoom, ViewPort.closest)
    }

    // MARK: the hand, 2026-11-26

    private func t(_ id: Int, _ x: CGFloat, _ y: CGFloat) -> PadTouch { PadTouch(id: id, x: x, y: y) }

    private func touch(_ mode: Bool, pan: Bool = false) -> PadEngine {
        let e = PadEngine()
        e.touchMode = mode
        e.pinchZoomsView = mode
        e.panView = pan
        return e
    }

    private func presses(_ o: [PadOutput]) -> Bool { o.contains { if case .button(_, down: true) = $0 { true } else { false } } }

    func testOnThePictureATapMayBeSlowerAndLessSteady() {
        for pan in [false, true] {
            var e = touch(true, pan: pan)
            _ = e.began([t(1, 100, 100)], at: 0)
            _ = e.moved([t(1, 109, 100)], at: 0.2)
            XCTAssertEqual(e.ended([1], at: 0.29), [.pointAt(CGPoint(x: 100, y: 100)), .click(.left), .haptic(.tap)])
            // a clear move before the hold is the pointer's, or the picture's: nothing is pressed
            e = touch(true, pan: pan)
            _ = e.began([t(1, 100, 100)], at: 0)
            XCTAssertFalse(presses(e.moved([t(1, 112, 100)], at: 0.39)))
            // held, then moved: press and drag, as before
            e = touch(true, pan: pan)
            _ = e.began([t(1, 100, 100)], at: 0)
            _ = e.tick(at: 0.41)
            XCTAssertTrue(presses(e.moved([t(1, 112, 100)], at: 0.45)))
            // held and lifted: a right click
            e = touch(true, pan: pan)
            _ = e.began([t(1, 100, 100)], at: 0)
            _ = e.tick(at: 0.41)
            XCTAssertTrue(e.ended([1], at: 0.8).contains(.click(.right)))
        }
        // a hold that drifted within the tap's reach, then a tremble: still held, a right click, never a drag
        var d = touch(true)
        _ = d.began([t(1, 100, 100)], at: 0)
        _ = d.moved([t(1, 108, 100)], at: 0.2)
        _ = d.tick(at: 0.41)
        XCTAssertFalse(presses(d.moved([t(1, 108.5, 100)], at: 0.45)))
        XCTAssertTrue(d.ended([1], at: 0.8).contains(.click(.right)))
        d = touch(true)
        _ = d.began([t(1, 100, 100)], at: 0)
        _ = d.moved([t(1, 108, 100)], at: 0.2)
        _ = d.tick(at: 0.41)
        XCTAssertTrue(presses(d.moved([t(1, 116, 100)], at: 0.45)))
        // the trackpad's are as they were: a thumb resting on it never clicks
        let e = touch(false)
        _ = e.began([t(1, 100, 100)], at: 0)
        XCTAssertEqual(e.ended([1], at: 0.3), [])
        _ = e.began([t(2, 100, 100)], at: 1)
        _ = e.moved([t(2, 109, 100)], at: 1.1)
        XCTAssertEqual(e.ended([2], at: 1.15), [], "nine points is a move there")
    }

    func testAFingerThatStoppedLeavesNothingCoasting() {
        // the picture
        var e = touch(true, pan: true)
        _ = e.began([t(1, 100, 100)], at: 0)
        for i in 1...6 { _ = e.moved([t(1, 100, 100 + CGFloat(i) * 20)], at: Double(i) * 0.016) }
        XCTAssertEqual(e.ended([1], at: 0.3), [.viewEnd])
        // two fingers scrolling
        e = touch(false)
        _ = e.began([t(1, 100, 100), t(2, 160, 100)], at: 0)
        for i in 1...6 { _ = e.moved([t(1, 100, 100 + CGFloat(i) * 20), t(2, 160, 100 + CGFloat(i) * 20)], at: Double(i) * 0.016) }
        XCTAssertEqual(e.ended([1, 2], at: 0.4), [.scroll(0, 0, .ended)])
    }

    func testAudioWhileTheSessionIsAwayIsKeptInOrderTheLastTenSeconds() {
        var h = HeldAudio()
        for i in 0..<120 { h.add(Data(repeating: UInt8(i), count: 3200)) }      // 12 s in 100 ms pieces
        let kept = h.take()
        XCTAssertEqual(kept.count, 100)
        XCTAssertEqual(kept.first?.first, 20)
        XCTAssertEqual(kept.last?.first, 119)
        XCTAssertTrue(h.take().isEmpty)
    }
}
