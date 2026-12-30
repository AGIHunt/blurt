import XCTest
@testable import BlurtCore

/// Settings → Storage → Models folder: what a move takes (never another tool's models), the switch, and what a failure, a
/// quit halfway or a missing disk leaves: no model is ever lost. With disk images: BLURT_TEST_VOLUME (moved to as well),
/// BLURT_TEST_CASE_VOLUME (case-sensitive), BLURT_TEST_FULL_VOLUME (30 MB left).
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

    var blurt: URL { disk.appendingPathComponent("Blurt Models", isDirectory: false) }
    var blurt2: URL { disk.appendingPathComponent("Blurt Models 2", isDirectory: false) }
    /// What a home holds once nothing is left of a move.
    func tidyHome(_ also: [String] = []) -> Bool {
        Set(((try? fm.contentsOfDirectory(atPath: home.path)) ?? []).filter { !["models-folder.json", "run"].contains($0) }) == Set(["models"] + also)
    }

    func testThePlanAndTheFolder() throws {
        XCTAssertEqual(Set(try ModelsFolder.plan(home: home).files.keys), ["asr/sensevoice/model.onnx", "silero_vad.onnx"])
        XCTAssertTrue(try ModelsFolder.plan(home: home).hasModels)
        XCTAssertFalse(try ModelsFolder.plan(home: root.appendingPathComponent("new")).hasModels)
        // an empty folder, always
        XCTAssertEqual(try ModelsFolder.place(disk, hasModels: true), .init(folder: blurt))
        try fm.createDirectory(at: blurt, withIntermediateDirectories: true)
        XCTAssertEqual(try ModelsFolder.place(disk, hasModels: true), .init(folder: blurt, new: false))
        try put("asr/other/model.onnx", "x", in: blurt)
        try put("notes.txt", "x", in: blurt2)
        XCTAssertEqual(try ModelsFolder.place(disk, hasModels: true).folder.lastPathComponent, "Blurt Models 3")
        XCTAssertEqual(try ModelsFolder.place(blurt, hasModels: true).folder.lastPathComponent, "Blurt Models 3", "beside it, not in it")
        // the folder that is there, only for a Mac without models, and only when it holds models
        XCTAssertEqual(try ModelsFolder.place(disk, hasModels: false), .init(folder: blurt, linked: true, new: false))
        XCTAssertEqual(try ModelsFolder.place(blurt2, hasModels: false).folder.lastPathComponent, "Blurt Models 3")
        lock(blurt, 0o300)
        XCTAssertThrowsError(try ModelsFolder.place(disk, hasModels: true))
        lock(blurt, 0o755)
    }

    func testRefusals() throws {
        XCTAssertEqual(ModelsFolder.refusal(home: home, to: nil), .same)
        XCTAssertEqual(ModelsFolder.refusal(home: home, to: models), .same)
        XCTAssertEqual(ModelsFolder.refusal(home: home, to: models.appendingPathComponent("asr")), .inside)
        XCTAssertNil(ModelsFolder.refusal(home: home, to: disk))
        try go(disk)
        XCTAssertEqual(ModelsFolder.refusal(home: home, to: disk), .same)
        XCTAssertEqual(ModelsFolder.refusal(home: home, to: blurt), .same)
        XCTAssertEqual(ModelsFolder.refusal(home: home, to: blurt.appendingPathComponent("asr")), .inside)
        XCTAssertNil(ModelsFolder.refusal(home: home, to: nil))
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
            try fm.removeItem(at: root); try setUpWithError()
            try there(URL(fileURLWithPath: v).standardizedFileURL)
        }
    }

    func there(_ disk: URL) throws {
        let whisper = try cached("other--Whisper", adopted: true)
        try fm.createSymbolicLink(at: models.appendingPathComponent("asr/linked"), withDestinationURL: whisper)
        try fm.createSymbolicLink(atPath: models.appendingPathComponent("asr/inside").path, withDestinationPath: models.path + "/asr/sensevoice")
        let to = disk.appendingPathComponent("Blurt Models", isDirectory: false)
        var last: (Int64, Int64) = (0, 0), switched = 0
        try ModelsFolder.move(home: home, to: disk, progress: { last = ($0, $1) }, beforeSwitch: {
            switched += 1
            XCTAssertFalse(self.isLink(self.models), "the old folder is in use until the switch")
            XCTAssertEqual(self.read("silero_vad.onnx"), "vad")
        })
        XCTAssertEqual(switched, 1)
        XCTAssertEqual(last.0, last.1)
        XCTAssertEqual(ModelsFolder.state(home: home), .chosen(to))
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        XCTAssertTrue(fm.fileExists(atPath: whisper.appendingPathComponent("blobs/1").path), "another tool's model stays")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: models.appendingPathComponent("asr/linked").path), whisper.path)
        XCTAssertEqual(read("asr/inside/model.onnx"), "sense")
        XCTAssertTrue(tidyHome(), "nothing is left behind")

        try go(nil)
        XCTAssertEqual(ModelsFolder.state(home: home), .standard)
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        XCTAssertEqual(read("asr/inside/model.onnx"), "sense")
        XCTAssertFalse(fm.fileExists(atPath: to.path))
        XCTAssertTrue(fm.fileExists(atPath: disk.path))
        XCTAssertTrue(tidyHome())
        XCTAssertNil(read(".blurt-models.json"))
    }

    func testAFailureLeavesTheOldFolderWorking() throws {
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: disk, cancelled: { true })) {
            XCTAssertEqual($0 as? ModelsFolder.Failure, .cancelled)
        }
        XCTAssertEqual(ModelsFolder.state(home: home), .standard)
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        XCTAssertFalse(fm.fileExists(atPath: blurt.path), "what was copied is gone")
        XCTAssertTrue(tidyHome())
        // a folder that was there stays, empty as it was
        try fm.createDirectory(at: blurt, withIntermediateDirectories: true)
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: disk, cancelled: { true }))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: blurt.path), [])
        // a file that can't be read
        lock(models.appendingPathComponent("silero_vad.onnx"), 0)
        XCTAssertThrowsError(try go(disk))
        lock(models.appendingPathComponent("silero_vad.onnx"), 0o644)
        XCTAssertTrue(tidyHome())
        // a disk that isn't there is never made
        XCTAssertThrowsError(try go(root.appendingPathComponent("nodisk")))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("nodisk").path))
    }

    /// The process ends after each step in turn, and the app is opened again.
    func testAQuitAtEveryStep() throws {
        try quitAtEveryStep(on: nil)
        if let v = ProcessInfo.processInfo.environment["BLURT_TEST_VOLUME"] { try quitAtEveryStep(on: URL(fileURLWithPath: v).standardizedFileURL) }
    }

    func quitAtEveryStep(on volume: URL?) throws {
        for back in [false, true] {
            func fresh() throws {
                try? fm.removeItem(at: root); try setUpWithError()
                if let v = volume { disk = v; try? fm.removeItem(at: blurt) }
                try put("asr/Qwen/config.json", "{}")
                try fm.createSymbolicLink(atPath: models.appendingPathComponent("asr/link").path, withDestinationPath: "Qwen")
                if back { try go(disk) }
            }
            try fresh()
            var steps: [String] = []
            try ModelsFolder.move(home: home, to: back ? nil : disk) { steps.append($0) }
            XCTAssertGreaterThan(steps.count, 15)
            for (i, name) in steps.enumerated() {
                let at = "\(back ? "back" : "there"), after “\(name)”"
                try fresh()
                var n = 0
                XCTAssertThrowsError(try ModelsFolder.move(home: home, to: back ? nil : disk) { _ in
                    defer { n += 1 }
                    if n == i { throw ModelsFolder.Quit() }
                }, at)
                func whole(_ when: String) {
                    XCTAssertEqual([read("asr/sensevoice/model.onnx"), read("silero_vad.onnx"), read("asr/Qwen/config.json"), read("asr/link/config.json")],
                                   ["sense", "vad", "{}", "{}"], "\(at): \(when)")
                }
                whole("before the clean-up")
                ModelsFolder.tidy(home: home)
                whole("after it")
                XCTAssertTrue(tidyHome(), "\(at): \((try? fm.contentsOfDirectory(atPath: home.path)) ?? [])")
                let moved = i >= steps.firstIndex(of: "switched")!
                XCTAssertEqual(ModelsFolder.state(home: home), moved == back ? .standard : .chosen(blurt), at)
                XCTAssertEqual(fm.fileExists(atPath: blurt.path), moved != back, "\(at): the other side is gone")
                try go(moved == back ? disk : nil)              // and it can move again
                whole("moved once more")
            }
        }
        if volume != nil { try? fm.removeItem(at: blurt) }
    }

    /// A quit in the clean-up itself: the next one goes on.
    func testAQuitWhileTheOldCopyIsDeleted() throws {
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: disk) { if $0.hasPrefix("deleted") { throw ModelsFolder.Quit() } })
        XCTAssertFalse(tidyHome())
        ModelsFolder.tidy(home: home)
        XCTAssertTrue(tidyHome())
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
    }

    func testAnOldCopyIsDeletedOnlyOnceTheFolderInUseIsWhole() throws {
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: disk) { if $0 == "switched" { throw ModelsFolder.Quit() } })
        try fm.removeItem(at: blurt.appendingPathComponent("asr/sensevoice/model.onnx"))
        ModelsFolder.tidy(home: home)
        XCTAssertEqual(copies(of: "model.onnx"), ["sense"], "the only copy")
        // and what was written into the old side stays
        try put("asr/sensevoice/model.onnx", "sense", in: blurt)
        let side = try XCTUnwrap(fm.contentsOfDirectory(atPath: home.path).first { $0.hasPrefix(".models-") })
        try put("asr/late.onnx", "late", in: home.appendingPathComponent(side))
        try put("silero_vad.onnx", "VAD", in: home.appendingPathComponent(side))
        ModelsFolder.tidy(home: home)
        XCTAssertTrue(tidyHome(["models-old"]))
        XCTAssertEqual(ModelsFolder.walkAll(home.appendingPathComponent("models-old")), ["asr/late.onnx", "silero_vad.onnx"])
    }

    func testAFolderAnotherMacFilled() throws {
        try put("asr/theirs/model.onnx", "theirs", in: blurt)
        try put("silero_vad.onnx", "vad", in: blurt)
        try fm.removeItem(at: models.appendingPathComponent("asr"))       // a new Mac: the voice detector only
        XCTAssertThrowsError(try go(disk, waiting: { try? self.put("voice.onnx", "arrived") }))
        XCTAssertEqual(read("voice.onnx"), "arrived", "a model that came during the wait isn't left behind")
        XCTAssertTrue(tidyHome())
        try fm.removeItem(at: models.appendingPathComponent("voice.onnx"))
        try go(disk)
        XCTAssertEqual(ModelsFolder.state(home: home), .chosen(blurt))
        XCTAssertEqual(read("asr/theirs/model.onnx"), "theirs")
        XCTAssertTrue(tidyHome())
        XCTAssertEqual(ModelsFolder.walkAll(blurt), ["asr/theirs/model.onnx", "silero_vad.onnx"], "nothing was written to it")
        // back: a copy comes along, and the folder stays as it was
        try go(nil)
        XCTAssertEqual(read("asr/theirs/model.onnx"), "theirs")
        XCTAssertEqual(ModelsFolder.walkAll(blurt), ["asr/theirs/model.onnx", "silero_vad.onnx"])
        // now it has models: a folder of its own
        try go(disk)
        XCTAssertEqual(ModelsFolder.state(home: home), .chosen(blurt2))
        // another disk of the same name isn't the one this Mac filled
        try fm.removeItem(at: blurt2.appendingPathComponent(".blurt-models.json"))
        try go(nil)
        XCTAssertEqual(read("asr/theirs/model.onnx", in: blurt2), "theirs")
    }

    func testNamesThatDifferOnlyInCase() throws {
        XCTAssertEqual(ModelsFolder.sameButForCase(["asr/Qwen/a", "asr/qwen/b"]), "asr/qwen")
        XCTAssertEqual(ModelsFolder.sameButForCase(["a/\u{e9}", "a/e\u{301}x", "a/E\u{301}"]), "a/\u{e9}")
        XCTAssertNil(ModelsFolder.sameButForCase(["asr/Qwen/a", "asr/Qwen/b", "polish/qwen/a"]))
        // a real case-sensitive disk to this one
        guard let v = ProcessInfo.processInfo.environment["BLURT_TEST_CASE_VOLUME"] else { return }
        let home = URL(fileURLWithPath: v).appendingPathComponent("home")
        try? fm.removeItem(at: home)
        try put("models/asr/Qwen/model.onnx", "big", in: home)
        try put("models/asr/qwen/model.onnx", "sml", in: home)
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: disk)) { XCTAssertEqual($0 as? ModelsFolder.Failure, .copy("asr/qwen")) }
        XCTAssertEqual(read("models/asr/Qwen/model.onnx", in: home), "big")
        XCTAssertEqual(read("models/asr/qwen/model.onnx", in: home), "sml")
        XCTAssertFalse(fm.fileExists(atPath: blurt.path))
    }

    func testAFullDisk() throws {
        // it fills up while the models are copied
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: disk) {
            if $0.hasPrefix("part") { throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)) }
        }) { guard case .noSpace? = $0 as? ModelsFolder.Failure else { return XCTFail("\($0)") } }
        XCTAssertFalse(fm.fileExists(atPath: blurt.path))
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        XCTAssertTrue(tidyHome())
        // a real one (a disk image with 30 MB left), past the check for room
        guard let v = ProcessInfo.processInfo.environment["BLURT_TEST_FULL_VOLUME"] else { return }
        let small = URL(fileURLWithPath: v)
        try Data(count: 60 << 20).write(to: models.appendingPathComponent("asr/big.onnx"))
        XCTAssertThrowsError(try go(small)) { guard case .noSpace? = $0 as? ModelsFolder.Failure else { return XCTFail("\($0)") } }
        let s = try XCTUnwrap(ModelsFolder.stamp(models.appendingPathComponent("asr/big.onnx")))
        XCTAssertThrowsError(try ModelsFolder.copy(models.appendingPathComponent("asr/big.onnx"), small.appendingPathComponent("x.part"), s, more: { _ in true }))
        try? fm.removeItem(at: small.appendingPathComponent("x.part"))
        XCTAssertEqual(ModelsFolder.stamp(models.appendingPathComponent("asr/big.onnx")), s)
    }

    func testADownloadIsWaitedFor() throws {
        try put("run/download-voice.onnx.lock", "", in: home)
        let fd = open(home.appendingPathComponent("run/download-voice.onnx.lock").path, O_RDWR)
        XCTAssertEqual(flock(fd, LOCK_EX), 0)
        XCTAssertTrue(ModelsFolder.downloading(home))
        try put("voice.onnx.part", "half")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.6) {
            try? self.fm.removeItem(at: self.models.appendingPathComponent("voice.onnx.part"))
            try? self.put("voice.onnx", "whole")
            close(fd)
        }
        try go(disk)
        XCTAssertEqual(read("voice.onnx"), "whole")
        XCTAssertNil(read("voice.onnx.part"))
        XCTAssertFalse(ModelsFolder.downloading(home))
    }

    func testADiskThatIsntConnected() throws {
        let unplugged = root.appendingPathComponent("unplugged")
        try go(disk)
        try fm.moveItem(at: disk, to: unplugged)
        XCTAssertEqual(ModelsFolder.state(home: home), .away(blurt, disk: nil))
        try fm.moveItem(at: unplugged, to: disk)
        XCTAssertEqual(ModelsFolder.state(home: home), .chosen(blurt))
        // back to the default folder without it: the models on the disk stay, also once it is back
        try fm.moveItem(at: disk, to: unplugged)
        try go(nil)
        XCTAssertEqual(ModelsFolder.state(home: home), .standard)
        try fm.moveItem(at: unplugged, to: disk)
        ModelsFolder.tidy(home: home)
        XCTAssertEqual(read("asr/sensevoice/model.onnx", in: blurt), "sense")
        // choosing it again, with nothing downloaded since, uses what is there
        try go(disk)
        XCTAssertEqual(ModelsFolder.state(home: home), .chosen(blurt))
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        // the old copy on a disk that was pulled right after the switch is deleted once it is back
        try go(nil)
        XCTAssertFalse(fm.fileExists(atPath: blurt.path))
        try go(disk)
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: nil) { if $0 == "saved" { throw ModelsFolder.Quit() } })
        try fm.moveItem(at: disk, to: unplugged)
        ModelsFolder.tidy(home: home)
        try fm.moveItem(at: unplugged, to: disk)
        ModelsFolder.tidy(home: home)
        XCTAssertFalse(fm.fileExists(atPath: blurt.path))
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        XCTAssertTrue(tidyHome())
    }

    // MARK: the second review's cases

    func testB1OnlyBlurtsOwnFilesGoToTheTrash() throws {
        let lm = root.appendingPathComponent("lmstudio")
        try put("mlx-community/Qwen/config.json", "{}", in: lm)
        func may(_ rel: String) -> Bool { ModelsFolder.mayTrash(models.appendingPathComponent(rel), home: home) }
        XCTAssertTrue(may("asr/sensevoice"))
        XCTAssertFalse(may("../recordings"))
        XCTAssertFalse(may(""))
        try fm.createSymbolicLink(at: models.appendingPathComponent("asr/Qwen"), withDestinationURL: lm.appendingPathComponent("mlx-community/Qwen"))
        XCTAssertFalse(may("asr/Qwen"), "a model linked in")
        try fm.createSymbolicLink(at: models.appendingPathComponent("polish"), withDestinationURL: lm.appendingPathComponent("mlx-community"))
        XCTAssertFalse(may("polish/Qwen"), "a kind linked in")
        // a folder chosen in Settings is Blurt's; one linked by hand to another tool's isn't
        try fm.removeItem(at: models.appendingPathComponent("polish"))
        try go(disk)
        XCTAssertTrue(may("asr/sensevoice"))
        XCTAssertFalse(may("asr/Qwen"))
        try fm.removeItem(at: models)
        try fm.createSymbolicLink(at: models, withDestinationURL: lm)
        XCTAssertFalse(may("mlx-community/Qwen"))
        XCTAssertFalse(may("mlx-community"))
    }

    /// Another Blurt starts while the models move, at every step: its clean-up leaves the move alone.
    func testB2ASecondBlurtAtEveryStep() throws {
        for back in [false, true] {
            if back { try go(disk) }
            var refused = 0
            try ModelsFolder.move(home: home, to: back ? nil : disk) { _ in
                ModelsFolder.tidy(home: self.home)
                XCTAssertEqual(self.read("asr/sensevoice/model.onnx"), "sense")
                XCTAssertThrowsError(try self.go(self.root.appendingPathComponent("hub"))) {
                    if $0 as? ModelsFolder.Failure == .busy { refused += 1 }
                }
            }
            XCTAssertGreaterThan(refused, 10)
            XCTAssertEqual(ModelsFolder.state(home: home), back ? .standard : .chosen(blurt))
            XCTAssertEqual([read("asr/sensevoice/model.onnx"), read("silero_vad.onnx")], ["sense", "vad"])
            XCTAssertTrue(tidyHome())
            if back { try fm.removeItem(at: root); try setUpWithError() }
        }
    }

    func testB3AFolderTwoMacsUseIsNeverEmptied() throws {
        let a = home!, b = root.appendingPathComponent("macB")
        try go(disk)                                                        // Mac A fills it
        try put("models/silero_vad.onnx", "vad", in: b)
        home = b
        try go(disk)                                                        // Mac B links to it
        XCTAssertEqual(ModelsFolder.state(home: b), .chosen(blurt))
        home = a
        try go(nil)                                                         // A moves back
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        home = b
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense", "B still has them")
        XCTAssertNil(read(".blurt-shared", in: a.appendingPathComponent("models")))
    }

    func testB4ADiskUnderAnotherName() throws {
        let vols = root.appendingPathComponent("Volumes"), ssd = vols.appendingPathComponent("SSD"), one = vols.appendingPathComponent("SSD 1")
        try fm.createDirectory(at: ssd.appendingPathComponent("AI"), withIntermediateDirectories: true)
        try go(ssd.appendingPathComponent("AI"))
        func look(_ v: [URL]) -> ModelsFolder.State { ModelsFolder.tidy(home: home, volumes: v, in: vols.path); return ModelsFolder.state(home: home) }
        func at(_ v: URL) -> URL { v.appendingPathComponent("AI/Blurt Models", isDirectory: false) }
        try fm.moveItem(at: ssd, to: one)
        XCTAssertTrue(look([]).isAway)
        XCTAssertEqual(look([one]), .chosen(at(one)))
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        // another disk took the name, with a models folder of its own
        try fm.moveItem(at: one, to: vols.appendingPathComponent("away"))
        try put("AI/Blurt Models/asr/theirs/model.onnx", "theirs", in: one)
        let before = try fm.subpathsOfDirectory(atPath: one.path)
        XCTAssertEqual(look([one]), .chosen(at(one)))
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath: one.path), before, "nothing is written to look")
        try fm.moveItem(at: vols.appendingPathComponent("away"), to: ssd)
        XCTAssertEqual(look([one, ssd]), .chosen(at(ssd)))
        // a folder the user linked by hand meanwhile stays the one in use
        let mine = root.appendingPathComponent("Volumes/other/mine")
        try fm.createDirectory(at: mine, withIntermediateDirectories: true)
        try fm.removeItem(at: models)
        try fm.createSymbolicLink(at: models, withDestinationURL: mine)
        XCTAssertEqual(look([one, ssd]).folder?.lastPathComponent, "mine")
        try fm.removeItem(at: models)
        try fm.createSymbolicLink(at: models, withDestinationURL: at(ssd))
        // two disks with the same id (one copied to the other): neither
        try fm.removeItem(at: one)
        try fm.copyItem(at: ssd, to: one)
        try fm.moveItem(at: ssd, to: vols.appendingPathComponent("SSD 2"))
        try fm.copyItem(at: one, to: vols.appendingPathComponent("SSD 3"))
        try fm.removeItem(at: one)
        XCTAssertTrue(look([vols.appendingPathComponent("SSD 2"), vols.appendingPathComponent("SSD 3")]).isAway)
    }

    func testB4PickingTheFolderAgainKeepsItAsThisMacs() throws {
        try put("asr/theirs/model.onnx", "theirs", in: blurt)
        try go(disk)
        XCTAssertEqual(ModelsFolder.state(home: home), .chosen(blurt2))
        // the default folder while the disk was away, then the disk again: this Mac's folder, not plain “Blurt Models”
        try fm.moveItem(at: disk, to: root.appendingPathComponent("unplugged"))
        try go(nil)
        try fm.moveItem(at: root.appendingPathComponent("unplugged"), to: disk)
        try go(disk)
        XCTAssertEqual(ModelsFolder.state(home: home), .chosen(blurt2))
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        try go(nil)
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        XCTAssertFalse(fm.fileExists(atPath: blurt2.path), "Move Back still cleans up")
        XCTAssertEqual(read("asr/theirs/model.onnx", in: blurt), "theirs")
    }

    func testB5AMissingSourceKeepsOnlyItsOwnCopy() throws {
        try put("asr/Qwen/config.json", "{}")
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: disk) { if $0 == "waited" { throw ModelsFolder.Quit() } })
        try fm.removeItem(at: models.appendingPathComponent("asr/sensevoice"))
        try put("asr/Qwen/config.json", "{\"new\"}")
        ModelsFolder.tidy(home: home)
        XCTAssertEqual(ModelsFolder.walkAll(blurt), ["asr/Qwen/config.json", "asr/sensevoice/model.onnx"], "the voice detector's copy went")
        XCTAssertTrue(tidyHome())
        // to the default folder: what is kept is where it can be found
        try fm.removeItem(at: blurt)
        try put("asr/sensevoice/model.onnx", "sense")
        try go(disk)
        XCTAssertThrowsError(try ModelsFolder.move(home: home, to: nil) { if $0 == "waited" { throw ModelsFolder.Quit() } })
        try fm.removeItem(at: models.appendingPathComponent("asr/sensevoice"))
        ModelsFolder.tidy(home: home)
        XCTAssertTrue(tidyHome(["models-old"]))
        XCTAssertEqual(ModelsFolder.walkAll(home.appendingPathComponent("models-old")), ["asr/sensevoice/model.onnx"])
    }

    func testB6UseDefaultAfterAQuitWithTheDiskGone() throws {
        for step in ["switched", "saved"] {
            try? fm.removeItem(at: root); try setUpWithError()
            XCTAssertThrowsError(try ModelsFolder.move(home: home, to: disk) { if $0 == step { throw ModelsFolder.Quit() } })
            try fm.moveItem(at: disk, to: root.appendingPathComponent("unplugged"))
            ModelsFolder.tidy(home: home)
            XCTAssertTrue(ModelsFolder.state(home: home).isAway)
            try go(nil)
            XCTAssertEqual(ModelsFolder.state(home: home), .standard)
            XCTAssertEqual([read("asr/sensevoice/model.onnx"), read("silero_vad.onnx")], ["sense", "vad"], step)
            XCTAssertTrue(tidyHome(), step)
            try fm.moveItem(at: root.appendingPathComponent("unplugged"), to: disk)
            ModelsFolder.tidy(home: home)
            XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        }
    }

    func testB7NotInAnotherAppsFolder() throws {
        let lm = root.appendingPathComponent("lmstudio")
        try fm.createDirectory(at: lm.appendingPathComponent("mlx-community"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: lm)
        for u in [lm, lm.appendingPathComponent("mlx-community"), root.appendingPathComponent("alias/mlx-community"), hub!] {
            XCTAssertEqual(ModelsFolder.refusal(home: home, to: u, others: [lm, hub]), .others)
        }
        XCTAssertNil(ModelsFolder.refusal(home: home, to: root, others: [lm, hub]), "beside them is fine")
        XCTAssertNil(ModelsFolder.refusal(home: home, to: disk, others: [lm, root.appendingPathComponent("none")]))
    }

    // MARK: the review's cases (2026-12-30)

    /// The move under test. `picked`: the folder the user picked (nil: the default one).
    func go(_ picked: URL?, waiting: @escaping () -> Void = {}) throws {
        try ModelsFolder.move(home: home, to: picked, beforeSwitch: waiting)
    }
    func lock(_ u: URL, _ mode: Int) { try? fm.setAttributes([.posixPermissions: mode], ofItemAtPath: u.path) }
    /// Every file named `name` under the root: what a move may not lose.
    func copies(of name: String) -> [String] {
        (fm.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []).filter { ($0 as NSString).lastPathComponent == name }
            .compactMap { read($0, in: root) }
    }

    func test1AFolderThatCantBeListedStopsTheMove() throws {
        try go(disk)
        let to = blurt
        for locked in [to, to.appendingPathComponent("asr/sensevoice")] {
            lock(locked, 0o300)
            XCTAssertThrowsError(try go(nil))
            ModelsFolder.tidy(home: home)
            lock(locked, 0o755)
            XCTAssertEqual(ModelsFolder.state(home: home), .chosen(to))
            XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        }
    }

    func test2AFailureKeepsWhatWasAtTheTarget() throws {
        let whisper = try cached("other--Whisper", adopted: true), to = disk.appendingPathComponent("Blurt Models")
        try fm.createSymbolicLink(at: models.appendingPathComponent("asr/linked"), withDestinationURL: whisper)
        try put("asr/linked/model.onnx", "the only copy", in: to)
        try? go(disk, waiting: { try? self.fm.removeItem(at: self.models) })
        XCTAssertEqual(read("asr/linked/model.onnx", in: to), "the only copy")
    }

    func test3TheSameSizeIsntTheSameFile() throws {
        try put("asr/sensevoice/model.onnx", "older", in: disk.appendingPathComponent("Blurt Models"))
        try go(disk)
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        XCTAssertEqual(ModelsFolder.state(home: home), .chosen(blurt2))
        XCTAssertEqual(Set(copies(of: "model.onnx")), ["sense", "older"])
    }

    func test4NothingIsWrittenThroughALinkAtTheTarget() throws {
        let lm = root.appendingPathComponent("lmstudio/Qwen"), to = disk.appendingPathComponent("Blurt Models")
        try put("config.json", "LM Studio's", in: lm)
        try fm.createDirectory(at: to.appendingPathComponent("asr"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: to.appendingPathComponent("asr/Qwen"), withDestinationURL: lm)
        try put("asr/Qwen/config.json", "Blurt's own")
        try go(disk)
        XCTAssertEqual(read("config.json", in: lm), "LM Studio's")
        XCTAssertEqual(read("asr/Qwen/config.json"), "Blurt's own")
    }

    func test6WhatHappensDuringTheWait() throws {
        // a file that arrives (the voiceprint download)
        try go(disk, waiting: { if self.read("voice.onnx") == nil { try? self.put("voice.onnx", "arrived") } })
        XCTAssertEqual(read("voice.onnx"), "arrived")
        // the disk is pulled
        try go(nil)
        let unplugged = root.appendingPathComponent("unplugged"), other = root.appendingPathComponent("other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        XCTAssertThrowsError(try go(other, waiting: { try? self.fm.moveItem(at: other, to: unplugged) }))
        ModelsFolder.tidy(home: home)
        XCTAssertEqual(ModelsFolder.state(home: home), .standard)
        XCTAssertEqual(read("asr/sensevoice/model.onnx"), "sense")
        XCTAssertEqual(read("voice.onnx"), "arrived")
    }

    func test7TheSharedCacheIsLeftAlone() throws {
        // Blurt downloaded it once (the record), the cache was cleaned, and another tool brought it again
        let repo = try cached("mlx-community--Qwen")
        try go(disk)
        XCTAssertEqual(read("snapshots/abc/config.json", in: repo), "{}")
        XCTAssertNotNil(read("asr/.hf/mlx-community--Qwen.json"), "still known as Blurt's download")
        try go(nil)
        XCTAssertEqual(read("snapshots/abc/config.json", in: repo), "{}")
    }
}

private extension ModelsFolder {
    /// The files in a folder, but for the mover's own.
    static func walkAll(_ d: URL) -> [String] { ((try? walk(d))?.files.keys).map { $0.sorted() } ?? [] }
}
