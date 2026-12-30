// BlurtCore/Loc.swift `tightened`: a key's name in a Chinese sentence.
import XCTest
@testable import BlurtCore

final class LocTightenedTests: XCTestCase {
    func testNoSpaceBetweenTwoChineseCharacters() {
        XCTAssertEqual(Loc.tightened("按一下 右 Option，\n说句话", at: "右 Option"), "按一下右 Option，\n说句话")
        XCTAssertEqual(Loc.tightened("按 右 Option 听写", at: "右 Option"), "按右 Option 听写")
    }

    func testEveryOtherSpaceStays() {
        XCTAssertEqual(Loc.tightened("按一下 fn，说句话", at: "fn"), "按一下 fn，说句话")
        XCTAssertEqual(Loc.tightened("Press Right Option", at: "Right Option"), "Press Right Option")
        XCTAssertEqual(Loc.tightened("在 App 里按", at: "右"), "在 App 里按")
    }
}
