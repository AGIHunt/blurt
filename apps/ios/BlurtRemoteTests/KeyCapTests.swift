import BlurtRemoteKit
import XCTest
@testable import BlurtRemote

/// One key's drawing (Keys/KeyCap.swift): words stay readable on every face, the wall comes out of the key's own height, and what the computer holds
/// can be told from what it doesn't.
final class KeyCapTests: XCTestCase {
    private let tones: [KeyTone] = [.plain, .strong, .blurt, .mint, .latched, .raised, .primary]

    private func rgba(_ c: UIColor) -> [CGFloat] {
        var r = CGFloat(0), g = CGFloat(0), b = CGFloat(0), a = CGFloat(0)
        c.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a]
    }

    private func light(_ c: [CGFloat]) -> CGFloat {
        let l = c.prefix(3).map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
    }

    /// WCAG, the ink laid over the face first: most of it is a white that lets the face through
    private func contrast(_ ink: UIColor, on face: UIColor) -> CGFloat {
        let i = rgba(ink), f = rgba(face)
        let a = light((0..<3).map { i[$0] * i[3] + f[$0] * (1 - i[3]) }), b = light(f)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func testWordsReadOnEveryFace() {
        for t in tones {
            let p = t.paint
            for (face, n) in [(p.face, "at rest"), (p.pressed, "pressed")] {
                XCTAssertGreaterThanOrEqual(contrast(p.ink, on: face), 4.5, "\(t) \(n)")
                XCTAssertGreaterThanOrEqual(contrast(p.small, on: face), 4.5, "\(t) \(n), the small line")
            }
            XCTAssertLessThan(light(rgba(p.wall)), light(rgba(p.face)), "\(t): the wall is the darker one")
            XCTAssertNotEqual(rgba(p.pressed), rgba(p.face), "\(t): with Reduce Motion the colour is all that says it")
        }
    }

    @MainActor
    func testTheWallIsInsideTheKey() {
        for h: CGFloat in [28, 38, 44, 52, 101] {
            let c = KeyCapView(frame: CGRect(x: 0, y: 0, width: 60, height: h))
            c.layoutIfNeeded()
            XCTAssertEqual(c.face.frame.minY, 0)
            XCTAssertEqual(c.face.frame.maxY, h - KeyCapView.wall(h), accuracy: 0.01)
            XCTAssertTrue((2...3).contains(KeyCapView.wall(h)), "\(h)")
            c.show(.plain, pressed: true)
            if !UIAccessibility.isReduceMotionEnabled { XCTAssertEqual(c.face.frame.maxY, h, accuracy: 0.01, "down, it covers the wall and goes no further") }
            c.show(.plain)
            XCTAssertEqual(c.face.frame.minY, 0)
        }
    }

    /// Held for the next key: down and outlined. Locked: down and filled. Under a finger: down, neither.
    @MainActor
    func testHeldOnceAndLockedAreToldApart() {
        let c = KeyCapView(frame: CGRect(x: 0, y: 0, width: 60, height: 52))
        c.layoutIfNeeded()
        c.show(.plain, held: true, outlined: true)
        XCTAssertTrue(c.isDown)
        XCTAssertGreaterThan(c.face.layer.borderWidth, 0)
        XCTAssertEqual(c.face.backgroundColor, KeyTone.plain.paint.face)
        c.show(.latched, held: true)
        XCTAssertTrue(c.isDown)
        XCTAssertEqual(c.face.layer.borderWidth, 0)
        XCTAssertEqual(c.face.backgroundColor, KeyTone.latched.paint.face)
        c.show(.plain, pressed: true)
        XCTAssertEqual(c.face.layer.borderWidth, 0)
        XCTAssertEqual(c.face.backgroundColor, KeyTone.plain.paint.pressed)
        c.show(.plain)
        XCTAssertFalse(c.isDown)
    }

    /// The talk key is the one with a colour at rest: no key on the pages is mint, and only Blurt's own are its grey.
    func testOnlyBlurtsKeysAreItsGrey() {
        for h in RemoteHost.allCases {
            let d = Deck.standard(for: h)
            for s in d.dock + d.sections.flatMap(\.slots) + Deck.catalogue(for: h).flatMap(\.slots) {
                switch s.action {
                case .blurt, .edit: XCTAssertEqual(s.tone, .blurt, s.title(on: h))
                case let .chord(c, _) where c == RemoteChord([], "Return"): XCTAssertEqual(s.tone, .strong)
                default: XCTAssertEqual(s.tone, .plain, s.title(on: h))
                }
            }
        }
    }
}
