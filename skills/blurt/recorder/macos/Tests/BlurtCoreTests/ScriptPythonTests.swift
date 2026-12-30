import XCTest
@testable import BlurtCore

final class ScriptPythonTests: XCTestCase {
    func testTheUsersOwnPythonNeverGetsIn() {
        let mine = ["PATH": "/usr/local/bin:/usr/bin", "UV_PYTHON": "3.15", "UV_PYTHON_PREFERENCE": "only-system", "UV_PYTHON_DOWNLOADS": "never",
                    "PYTHONPATH": "/Users/me/lib", "VIRTUAL_ENV": "/Users/me/.venv", "HF_HOME": "/Volumes/Models"]
        let e = ScriptPython.environment(mine, version: "3.14", appleSilicon: true, mirror: false)
        XCTAssertEqual(e["UV_PYTHON"], "cpython-3.14-macos-aarch64")        // not an Intel one, not another version
        XCTAssertEqual(e["UV_PYTHON_PREFERENCE"], "managed")
        XCTAssertEqual(e["UV_PYTHON_DOWNLOADS"], "automatic")
        XCTAssertNil(e["PYTHONPATH"]); XCTAssertNil(e["VIRTUAL_ENV"]); XCTAssertNil(e["UV_PYTHON_INSTALL_MIRROR"])
        XCTAssertEqual(e["HF_HOME"], "/Volumes/Models")                     // everything else as the user has it
        XCTAssertEqual(e["PATH"], mine["PATH"])
        XCTAssertEqual(ScriptPython.environment([:], version: "3.14", appleSilicon: false, mirror: false)["UV_PYTHON"], "cpython-3.14-macos-x86_64")
        XCTAssertNil(ScriptPython.environment(["UV_PYTHON": "3.15"], version: nil, appleSilicon: true, mirror: false)["UV_PYTHON"])
    }

    func testTheMirrorUnlessTheUserHasOne() {
        XCTAssertEqual(ScriptPython.environment([:], version: "3.14", appleSilicon: true, mirror: true)["UV_PYTHON_INSTALL_MIRROR"], ScriptPython.mirrorURL)
        XCTAssertEqual(ScriptPython.environment(["UV_PYTHON_INSTALL_MIRROR": "https://x"], version: "3.14", appleSilicon: true, mirror: true)["UV_PYTHON_INSTALL_MIRROR"], "https://x")
    }

    func testTheVersionFile() throws {
        XCTAssertEqual(ScriptPython.version(in: "# why\n\n 3.14 \n"), "3.14")
        XCTAssertNil(ScriptPython.version(in: "# nothing\n"))
        let f = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../scripts/.python-version")
        XCTAssertNotNil(ScriptPython.version(in: try String(contentsOf: f, encoding: .utf8)))
    }
}
