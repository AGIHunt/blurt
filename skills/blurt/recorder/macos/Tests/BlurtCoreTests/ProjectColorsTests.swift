// BlurtCore/Projects/ProjectColors.swift: no two projects look the same while there are colours left.
import XCTest
@testable import BlurtCore

final class ProjectColorsTests: XCTestCase {
    func testUpToThePalettesSizeNoTwoShare() {
        for n in 1...8 {
            let ids = (0..<n).map { "orbit-\($0)" }
            XCTAssertEqual(Set(ProjectColors.assign(ids, of: 8).values).count, n)
        }
    }

    func testTheOrderGivenChangesNothing() {
        let ids = ["orbit-web", "orbit-ios", "billing", "docs"]
        XCTAssertEqual(ProjectColors.assign(ids, of: 8), ProjectColors.assign(ids.reversed(), of: 8))
    }

    func testAProjectAloneHasItsOwnColour() {
        XCTAssertEqual(ProjectColors.assign(["orbit-web"], of: 8), ["orbit-web": ProjectColors.hashed("orbit-web", of: 8)])
    }

    func testMoreProjectsThanColoursShare() {
        let ids = (0..<20).map { "p\($0)" }, c = ProjectColors.assign(ids, of: 8)
        XCTAssertEqual(c.count, 20)
        XCTAssertEqual(Set(c.values), Set(0..<8))
    }
}
