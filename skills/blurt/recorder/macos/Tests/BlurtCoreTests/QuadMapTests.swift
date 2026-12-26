// BlurtCore/QuadMap.swift: letters drawn on the rendered keyboard's keys.
import XCTest
@testable import BlurtCore

final class QuadMapTests: XCTestCase {
    func testTheCornersLandOnTheFacesCorners() throws {
        // the A key as the picture has it
        let q = [CGPoint(x: 269.2, y: 857.7), CGPoint(x: 519.8, y: 772.9), CGPoint(x: 621.6, y: 955.2), CGPoint(x: 360.9, y: 1048.5)]
        let m = try XCTUnwrap(QuadMap(from: CGSize(width: 100, height: 80), to: q))
        for (p, want) in zip([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 80), CGPoint(x: 0, y: 80)], q) {
            XCTAssertEqual(m.apply(p).x, want.x, accuracy: 0.001)
            XCTAssertEqual(m.apply(p).y, want.y, accuracy: 0.001)
        }
        // the middle of the drawing is where the face's diagonals cross
        let mid = m.apply(CGPoint(x: 50, y: 40))
        let cross = { (a: CGPoint, b: CGPoint, p: CGPoint) in (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) }
        XCTAssertEqual(cross(q[0], q[2], mid), 0, accuracy: 0.01)
        XCTAssertEqual(cross(q[1], q[3], mid), 0, accuracy: 0.01)
    }

    func testAFlatFaceIsAPlainScale() throws {
        let q = [CGPoint(x: 10, y: 20), CGPoint(x: 210, y: 20), CGPoint(x: 210, y: 120), CGPoint(x: 10, y: 120)]
        let m = try XCTUnwrap(QuadMap(from: CGSize(width: 100, height: 100), to: q))
        XCTAssertEqual(m.apply(CGPoint(x: 25, y: 50)), CGPoint(x: 60, y: 70))
        XCTAssertEqual(m.g, 0)
        XCTAssertEqual(m.h, 0)
    }

    func testWhatIsNoFaceHasNoMap() {
        XCTAssertNil(QuadMap(from: CGSize(width: 10, height: 10), to: []))
        XCTAssertNil(QuadMap(from: .zero, to: Array(repeating: .zero, count: 4)))
        XCTAssertNil(QuadMap(from: CGSize(width: 10, height: 10), to: [0, 1, 2, 3].map { CGPoint(x: $0, y: $0) }))
    }
}
