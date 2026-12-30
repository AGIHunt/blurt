import XCTest
@testable import BlurtCore

/// Settings → Storage → Models folder: what a move takes (never another tool's models), the switch, and what a failure, a
/// quit halfway or a missing disk leaves. BLURT_TEST_VOLUME: a second disk to move to as well (a disk image).
final class ModelsFolderTests: XCTestCase {
    var root: URL!, home: URL!, hub: URL!, disk: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("models-folder-\(UUID().uuidString)").resolvingSymlinksInPath()
        home = root.appendingPathComponent("home"); hub = root.appendingPathComponent("hub"); disk = root.appendingPathComponent("disk")
        for d in [home!, hub!, disk!] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        try put("asr/sensevoice/model.onnx", "sense")
        try put("silero_vad.onnx", "vad")
    }
    override func tearDown() { try? fm.removeItem(at: root) }

    var models: URL { home.appendingPathComponent("models") }
    func put(_ rel: String, _ body: String, in d: URL? = nil) throws {
        let u = (d ?? models).appendingPathComponent(rel)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(body.utf8).write(to: u)
    }
    func read(_ rel: String, in d: URL? = nil) -> String? { try? String(contentsOf: (d ?? models).appendingPathComponent(rel), encoding: .utf8) }
    func isLink(_ u: URL) -> Bool { (try? fm.destinationOfSymbolicLink(atPath: u.path)) != nil }

    /// A model in the Hugging Face cache as snapshot_download leaves it (links into blobs), with a setup's record or not.
    @discardableResult
    func cached(_ id: String, kind: String = "asr", record: Bool = true, adopted: Bool = false) throws -> URL {
        let repo = hub.appendingPathComponent("models--" + id), snap = repo.appendingPathComponent("snapshots/abc")
        try put("blobs/1", "weights of \(id)", in: repo); try put("blobs/2", "{}", in: repo)
        try fm.createDirectory(at: snap, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: snap.appendingPathComponent("model.safetensors").path, withDestinationPath: "../../blobs/1")
        try fm.createSymbolicLink(atPath: snap.appendingPathComponent("config.json").path, withDestinationPath: "../../blobs/2")
        if record {
            var o: [String: Any] = ["snapshot": "abc", "files": ["config.json", "model.safetensors"]]
            if adopted { o["adopted"] = true }
            try put("\(kind)/.hf/\(id).json", String(decoding: JSONSerialization.data(withJSONObject: o), as: UTF8.self))
        }
        return repo
    }

    func testThePlanTakesOnlyWhatBlurtDownloaded() throws {
        try cached("mlx-community--Qwen")
        try cached("mlx-community--Gemma", kind: "polish")
        try cached("other--Whisper", adopted: true)
        try cached("other--Llama", record: false)
        let shared = try cached("mlx-community--Shared")
        try fm.createDirectory(at: shared.appendingPathComponent("snapshots/def"), withIntermediateDirectories: true)   // another version
        let p = ModelsFolder.plan(home: home, hub: hub)
        XCTAssertEqual(p.repos.map(\.lastPathComponent), ["models--mlx-community--Qwen", "models--mlx-community--Gemma"])
        XCTAssertEqual(Set(p.files.map(\.to)), ["asr/sensevoice/model.onnx", "silero_vad.onnx", "asr/.hf/other--Whisper.json",
                                                "asr/.hf/mlx-community--Shared.json", "asr/Qwen/config.json", "asr/Qwen/model.safetensors",
                                                "polish/Gemma/config.json", "polish/Gemma/model.safetensors"])
        XCTAssertEqual(p.files.first { $0.to == "asr/Qwen/model.safetensors" }?.size, Int64("weights of mlx-community--Qwen".utf8.count))
        // back to the default folder nothing is taken from the cache
        XCTAssertTrue(ModelsFolder.plan(home: home, hub: nil).repos.isEmpty)
    }

    func testRefusalsAndTheTarget() {
        XCTAssertEqual(ModelsFolder.target(disk), disk.appendingPathComponent("Blurt Models"))
        XCTAssertEqual(ModelsFolder.target(ModelsFolder.target(disk)), disk.appendingPathComponent("Blurt Models"))
        XCTAssertEqual(ModelsFolder.refusal(home: home, to: nil), .same)
        XCTAssertEqual(ModelsFolder.refusal(home: home, to: ModelsFolder.target(models.appendingPathComponent("asr"))), .inside)
        XCTAssertNil(ModelsFolder.refusal(home: home, to: ModelsFolder.target(disk)))
        XCTAssertEqual(ModelsFolder.missingDisk(URL(fileURLWithPath: "/Volumes/SSD/AI/Blurt Models"), exists: { _ in false }), "SSD")
        XCTAssertNil(ModelsFolder.missingDisk(URL(fileURLWithPath: "/Volumes/SSD/AI/Blurt Models"), exists: { _ in true }))
        XCTAssertNil(ModelsFolder.missingDisk(URL(fileURLWithPath: "/Users/me/AI/Blurt Models"), exists: { _ in false }))
    }

    /// The app looks where the scripts look: the login shell's HF_HOME, which an app opened from Finder doesn't have itself.
    func testTheCacheIsTheScripts() {
        XCTAssertEqual(ModelsFolder.hub(env: ["HF_HOME": "/Volumes/AI/hf"]).path, "/Volumes/AI/hf/hub")
        XCTAssertEqual(ModelsFolder.hub(env: ["HF_HOME": "/Volumes/AI/hf", "HF_HUB_CACHE": "/hub"]).path, "/hub")
        XCTAssertEqual(ModelsFolder.hub(env: ["HF_HOME": ""]).path, NSHomeDirectory() + "/.cache/huggingface/hub")
    }

    func testThereAndBack() throws {
        try there(disk)
        if let v = ProcessInfo.processInfo.environment["BLURT_TEST_VOLUME"] {
            try? fm.removeItem(atPath: v + "/Blurt Models")
            try? fm.removeItem(at: models); try setUpWithError()
            try there(URL(fileURLWithPath: v))
        }
    }

    func there(_ disk: URL) throws {
        let qwen = try cached("mlx-community--Qwen"), whisper = try cached("other--Whisper", adopted: true)
        try fm.createSymbolicLink(at: models.appendingPathComponent("asr/linked"), withDestinationURL: whisper)
        let to = ModelsFolder.target(disk)
        var last: (Int64, Int64) = (0, 0), switched = 0
        try ModelsFolder.move(home: home, to: to, hub: hub, progress: { last = ($0, $1) }, beforeSwitch: {
            switched += 1
            XCTAssertFalse(self.isLink(self.models), "the old folder is in use until the switch")
            XCTAssertEqual(self.read("silero_vad.onnx"), "vad")
        })
        XCTAssertEqual(switched, 1)
        XCTAssertEqual(last.0, last.1)
        XCTAssertEqual(ModelsFolder.state(home: home), .chosen(to))
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        XCTAssertEqual(read("asr/Qwen/model.safetensors"), "weights of mlx-community--Qwen")
        XCTAssertFalse(isLink(to.appendingPathComponent("asr/Qwen/model.safetensors")), "plain files, not links into the cache")
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: to.appendingPathComponent("asr/Qwen/.blurt-manifest.json")))
        XCTAssertEqual((manifest as? [[String: Any]])?.compactMap { $0["path"] as? String }, ["config.json", "model.safetensors"])
        XCTAssertNil(read("asr/.hf/mlx-community--Qwen.json"))
        XCTAssertFalse(fm.fileExists(atPath: qwen.path), "its copy in the cache is gone")
        XCTAssertTrue(fm.fileExists(atPath: whisper.appendingPathComponent("blobs/1").path), "another tool's model stays")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: models.appendingPathComponent("asr/linked").path), whisper.path)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home.path), ["models"], "nothing is left behind")

        try ModelsFolder.move(home: home, to: nil, hub: hub)
        XCTAssertEqual(ModelsFolder.state(home: home), .standard)
        XCTAssertEqual(read("asr/Qwen/config.json"), "{}")
        XCTAssertFalse(fm.fileExists(atPath: to.path))
        XCTAssertTrue(fm.fileExists(atPath: disk.path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home.path), ["models"])
    }

    func testAFailureLeavesTheOldFolderWorking() throws {
        let qwen = try cached("mlx-community--Qwen"), to = ModelsFolder.target(disk)
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: to, hub: hub, cancelled: { true })) {
            XCTAssertEqual($0 as? ModelsFolder.Failure, .cancelled)
        }
        XCTAssertEqual(ModelsFolder.state(home: home), .standard)
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        XCTAssertTrue(fm.fileExists(atPath: qwen.path))
        XCTAssertFalse(fm.fileExists(atPath: to.path), "what was copied is gone")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home.path), ["models"])
        // a folder that was there keeps what was in it
        try put("asr/mine/model.onnx", "mine", in: to)
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: to, hub: hub, cancelled: { true }))
        XCTAssertEqual(ModelsFolder.walk(to), ["asr/mine/model.onnx"])
        // a disk that isn't there is never made
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: ModelsFolder.target(root.appendingPathComponent("nodisk")), hub: hub))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("nodisk").path))
    }

    func testAQuitHalfwayIsTidiedAtTheNextLaunch() throws {
        let to = ModelsFolder.target(disk)
        func journal(_ old: [String]) throws {
            try JSONSerialization.data(withJSONObject: ["to": to.path, "made": true, "old": old] as [String: Any])
                .write(to: home.appendingPathComponent("models-move.json"))
        }
        // before the switch: the half copy goes
        try put("asr/half.part", "x", in: to); try journal([])
        try fm.createSymbolicLink(at: home.appendingPathComponent(".models-next"), withDestinationURL: to)
        ModelsFolder.tidy(home: home)
        XCTAssertFalse(fm.fileExists(atPath: to.path))
        XCTAssertEqual(read("silero_vad.onnx"), "vad")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home.path), ["models"])
        // after it: the old side goes, and the cached copy; never a folder that isn't Blurt's
        let qwen = try cached("mlx-community--Qwen")
        try put("silero_vad.onnx", "vad", in: to)
        try fm.moveItem(at: models, to: home.appendingPathComponent(".models-next"))
        try fm.createSymbolicLink(at: models, withDestinationURL: to)
        try journal([qwen.path, disk.path, to.path])
        ModelsFolder.tidy(home: home)
        XCTAssertFalse(fm.fileExists(atPath: qwen.path))
        XCTAssertEqual(read("silero_vad.onnx"), "vad")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home.path), ["models"])
    }

    func testADiskThatIsntConnected() throws {
        let to = ModelsFolder.target(disk), unplugged = root.appendingPathComponent("unplugged")
        try ModelsFolder.move(home: home, to: to, hub: nil)
        try fm.moveItem(at: disk, to: unplugged)
        XCTAssertEqual(ModelsFolder.state(home: home), .away(to, disk: nil))
        try fm.moveItem(at: unplugged, to: disk)
        XCTAssertEqual(ModelsFolder.state(home: home), .chosen(to))
        // back to the default folder without it: the models on the disk stay, also once it is back
        try fm.moveItem(at: disk, to: unplugged)
        try ModelsFolder.move(home: home, to: nil, hub: nil)
        XCTAssertEqual(ModelsFolder.state(home: home), .standard)
        try fm.moveItem(at: unplugged, to: disk)
        ModelsFolder.tidy(home: home)
        XCTAssertEqual(read("asr/sensevoice/model.onnx", in: to), "sense")
        // choosing it again takes what is there and adds the rest
        try put("polish/new/config.json", "{}")
        try ModelsFolder.move(home: home, to: to, hub: nil)
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        XCTAssertEqual(read("polish/new/config.json"), "{}")
    }
}
