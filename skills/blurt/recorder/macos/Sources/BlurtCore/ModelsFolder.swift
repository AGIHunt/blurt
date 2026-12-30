// Settings → Storage → Models folder (docs/design/desktop-app.md §2.2 "The models folder"): where the models are, and
// moving them. Only the models: recordings, history and settings stay in $BLURT_HOME.
//
//   the folder   $BLURT_HOME/models, or a link there to `<chosen>/Blurt Models`: every script and the app keep reading
//                $BLURT_HOME/models. The link is the whole setting. One that leads nowhere is a disk that isn't connected
//                (`State.away`); nothing is downloaded or made in its place (model_copies.py).
//   what moves   everything in the models folder; and, to a chosen folder, the models Blurt itself downloaded into the
//                shared Hugging Face cache (the record a setup leaves, without "adopted"), as plain files where a
//                download into the chosen folder would put them. Another tool's models never move.
//   how          copied file by file (a clone where the disk can), sizes checked, a second pass for what changed
//                meanwhile, then the link and the folder change places in one step (renamex_np RENAME_SWAP) — until that
//                moment the old folder is untouched and in use — and only then the old copy is deleted.
//   cut short    $BLURT_HOME/models-move.json names what a move made and what it is to delete; `.models-next` holds the
//                other side of the swap. `tidy` (at launch) deletes whichever side isn't in use.
import Foundation

public enum ModelsFolder {
    /// The folder made inside the one the user picks.
    public static let name = "Blurt Models"
    /// Room left on the disk beyond what is copied (bytes), as the desktop app's data folder.
    static let margin: Int64 = 200_000_000
    /// The models folder's parts that hold a folder per model, each with its `.hf` records.
    static let kinds = ["asr", "polish", "screen_text"]

    static func link(_ home: URL) -> URL { home.appendingPathComponent("models") }
    static func next(_ home: URL) -> URL { home.appendingPathComponent(".models-next") }
    static func journal(_ home: URL) -> URL { home.appendingPathComponent("models-move.json") }

    // MARK: where they are

    public enum State: Equatable {
        case standard
        case chosen(URL)
        /// the chosen folder can't be reached. `disk`: the name of its disk when that is what is missing
        case away(URL, disk: String?)

        public var isAway: Bool { if case .away = self { return true } else { return false } }
        /// `<chosen>/Blurt Models` (nil: the default)
        public var folder: URL? {
            switch self {
            case .standard: return nil
            case .chosen(let u), .away(let u, _): return u
            }
        }
    }

    public static func state(home: URL = BlurtPaths.home) -> State {
        guard let to = try? FileManager.default.destinationOfSymbolicLink(atPath: link(home).path) else { return .standard }
        let u = URL(fileURLWithPath: URL(fileURLWithPath: to, relativeTo: home).standardizedFileURL.path, isDirectory: false)
        return isDirectory(u) ? .chosen(u) : .away(u, disk: missingDisk(u))
    }

    /// The disk a folder is on, when it is an external one that isn't there: /Volumes/SSD/… with no /Volumes/SSD.
    static func missingDisk(_ u: URL, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String? {
        let c = u.standardizedFileURL.pathComponents
        guard c.count > 2, c[1] == "Volumes", !exists("/Volumes/" + c[2]) else { return nil }
        return c[2]
    }

    /// Where the models go for a picked folder: `Blurt Models` in it, or itself when it is one.
    public static func target(_ picked: URL) -> URL {
        let u = URL(fileURLWithPath: picked.standardizedFileURL.path, isDirectory: false)
        return u.lastPathComponent == name ? u : u.appendingPathComponent(name, isDirectory: false)
    }

    /// The Hugging Face cache, as the scripts find it (model_copies.py hf_cache). `env`: what the scripts run with — the
    /// login shell's HF_HOME too: an app opened from Finder doesn't have it, and offered to download a model that is there.
    public static func hub(env: [String: String]) -> URL {
        if let c = env["HF_HUB_CACHE"], !c.isEmpty { return URL(fileURLWithPath: c) }
        let home = env["HF_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/huggingface")
        return home.appendingPathComponent("hub")
    }

    // MARK: the plan (reads the disk, changes nothing)

    public enum Refusal: String, Equatable { case same, inside }

    public struct File: Equatable {
        public let from: URL
        /// its place in the models folder ("asr/Qwen3-ASR-1.7B-8bit/config.json")
        public let to: String
        public let size: Int64
    }

    public struct Plan: Equatable {
        public var files: [File] = []
        /// links in the models folder, made again as they are: (place, where it leads)
        public var links: [[String]] = []
        /// folders of the Hugging Face cache whose model moves with the rest: deleted after the switch
        public var repos: [URL] = []
        /// the models among `repos`, as folders in the models folder, for their list of files
        var manifests: [String] = []
        public var bytes: Int64 { files.reduce(0) { $0 + $1.size } }
    }

    /// Why the models can't go to `to` (nil: they can). `to` nil: the default folder.
    public static func refusal(home: URL, to: URL?) -> Refusal? {
        let now = real(link(home))
        guard let to = to else { return state(home: home) == .standard ? .same : nil }
        if state(home: home).folder?.path == to.standardizedFileURL.path || real(to).path == now.path { return .same }
        if inside(real(to), now) || inside(now, real(to)) { return .inside }
        return nil
    }

    /// What a move copies. `hub`: the Hugging Face cache, where Blurt's own downloads are taken from (nil: none are —
    /// back to the default folder).
    public static func plan(home: URL, hub: URL?) -> Plan {
        let from = link(home).resolvingSymlinksInPath()
        var p = Plan()
        var taken = Set<String>()
        if let hub = hub {
            for kind in kinds {
                let records = from.appendingPathComponent("\(kind)/.hf")
                for r in names(records) where r.hasSuffix(".json") {
                    guard let m = ownDownload(records.appendingPathComponent(r), hub: hub) else { continue }
                    let folder = "\(kind)/\(m.name)"
                    guard !exists(from.appendingPathComponent(folder)) else { continue }
                    p.files += m.files.map { File(from: $0.from, to: "\(folder)/\($0.to)", size: $0.size) }
                    p.repos.append(m.repo)
                    p.manifests.append(folder)
                    taken.insert("\(kind)/.hf/\(r)")
                }
            }
        }
        for rel in walk(from) where !taken.contains(rel) {
            let u = from.appendingPathComponent(rel)
            if let leads = try? FileManager.default.destinationOfSymbolicLink(atPath: u.path) {
                // a model linked in by hand: the same link, by its full path when it leads out of the folder
                let t = URL(fileURLWithPath: leads, relativeTo: u.deletingLastPathComponent()).standardizedFileURL
                p.links.append([rel, leads.hasPrefix("/") || inside(t, from) ? leads : t.path])
            } else { p.files.append(File(from: u, to: rel, size: size(u))) }
        }
        return p
    }

    /// A model a Blurt setup downloaded into the Hugging Face cache, from its record: nil when another tool brought it
    /// ("adopted"), when a file is gone, or when the cache holds more of that repo than the setup brought (another
    /// version, another tool's files): then it stays.
    static func ownDownload(_ record: URL, hub: URL) -> (name: String, repo: URL, files: [File])? {
        guard let o = json(record) as? [String: Any], o["adopted"] as? Bool != true, let snap = o["snapshot"] as? String,
              let list = o["files"] as? [String], !snap.isEmpty, !list.isEmpty else { return nil }
        let id = record.deletingPathExtension().lastPathComponent           // org--name
        guard let cut = id.range(of: "--"), !id[cut.upperBound...].isEmpty else { return nil }
        let repo = hub.appendingPathComponent("models--" + id), d = repo.appendingPathComponent("snapshots/" + snap)
        guard names(repo.appendingPathComponent("snapshots")).filter({ !$0.hasPrefix(".") }) == [snap],
              Set(walk(d)) == Set(list) else { return nil }
        let files = list.sorted().map { f -> File in
            let u = d.appendingPathComponent(f).resolvingSymlinksInPath()
            return File(from: u, to: f, size: size(u))
        }
        guard files.allSatisfy({ isFile($0.from) }) else { return nil }
        return (String(id[cut.upperBound...]), repo, files)
    }

    /// What isn't at the new place yet, and the room it takes there (bytes): nothing for files the disk can clone.
    public static func room(_ p: Plan, to: URL) -> (needed: Int64, free: Int64?) {
        let v = try? existing(to).resourceValues(forKeys: [.volumeIdentifierKey, .volumeSupportsFileCloningKey])
        func clones(_ u: URL) -> Bool {
            guard v?.volumeSupportsFileCloning == true, let a = v?.volumeIdentifier,
                  let b = (try? u.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier else { return false }
            return a.isEqual(b)
        }
        let n = p.files.filter { !there($0, to) && !clones($0.from) }.reduce(Int64(0)) { $0 + $1.size }
        return (n == 0 ? 0 : n + margin, free(to))
    }

    /// Free space for a folder (or where it would be), in bytes. nil: it couldn't be read.
    public static func free(_ u: URL) -> Int64? {
        let v = try? existing(u).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // 0 for "important usage" is what a disk that isn't APFS answers
        return v?.volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? $0 : nil } ?? v?.volumeAvailableCapacity.map(Int64.init)
    }

    private static func existing(_ u: URL) -> URL {
        var d = u
        while !exists(d), d.pathComponents.count > 1 { d.deleteLastPathComponent() }
        return d
    }

    // MARK: the move

    public enum Failure: Error, Equatable { case cancelled, noSpace(needed: Int64, free: Int64), copy(String) }

    /// Copies the models to `to` (nil: the default folder) and switches to it; the old copy is deleted last. Blocking,
    /// off the main thread. `progress(done, total)` in bytes; `beforeSwitch`: the model servers end here (and a dictation
    /// under way is waited for). Throws with the old folder as it was and still in use.
    public static func move(home: URL, to: URL?, hub: URL?, progress: (Int64, Int64) -> Void = { _, _ in },
                            cancelled: () -> Bool = { false }, beforeSwitch: () -> Void = {}) throws {
        let fm = FileManager.default
        tidy(home: home)
        // a folder that can't be reached: nothing to copy, only the link to change — and its models stay on their disk
        let was = state(home: home), old = was.isAway ? nil : was.folder, side = next(home)
        let hub = to == nil ? nil : hub
        let target = to ?? side
        let made = !exists(target)
        var created: [URL] = []
        do {
            var p = plan(home: home, hub: hub)
            let r = room(p, to: target)
            if let free = r.free, r.needed > free { throw Failure.noSpace(needed: r.needed, free: free) }
            save(["to": to?.path ?? "", "made": made && to != nil, "old": []], journal(home))
            if made { try fm.createDirectory(at: target, withIntermediateDirectories: false) }     // never a disk's own folder
            // a second pass (a third…) for a file that came in while the first ran
            for pass in 0..<4 {
                let left = p.files.filter { !there($0, target) }
                if left.isEmpty, pass > 0 { break }
                if pass == 3 { throw Failure.copy("the models folder keeps changing") }
                var done = p.bytes - left.reduce(0) { $0 + $1.size }
                for f in left {
                    let dest = target.appendingPathComponent(f.to)
                    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if !exists(dest) { created.append(dest) }
                    try copy(f, dest) { n in
                        progress(done + n, p.bytes)
                        return !cancelled()
                    }
                    done += f.size
                    progress(done, p.bytes)
                }
                p = plan(home: home, hub: hub)
            }
            for l in p.links {
                let dest = target.appendingPathComponent(l[0])
                guard (try? fm.destinationOfSymbolicLink(atPath: dest.path)) != l[1] else { continue }
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                created.append(dest)
                try fm.createSymbolicLink(atPath: dest.path, withDestinationPath: l[1])
            }
            // the list of its files a download leaves (_common.folder_complete): whole means every one of them
            for m in p.manifests {
                let files = p.files.filter { $0.to.hasPrefix(m + "/") }
                let list = files.map { ["path": String($0.to.dropFirst(m.count + 1)), "size": $0.size] as [String: Any] }
                try JSONSerialization.data(withJSONObject: list).write(to: target.appendingPathComponent(m + "/.blurt-manifest.json"))
            }
            for f in p.files where !there(f, target) { throw Failure.copy(f.to) }
            beforeSwitch()
            if cancelled() { throw Failure.cancelled }
            if to != nil { try fm.createSymbolicLink(at: side, withDestinationURL: target) }
            save(["to": to?.path ?? "", "made": made && to != nil, "old": ([old].compactMap { $0 } + p.repos).map(\.path)], journal(home))
            if !linkExists(link(home)) { try fm.createDirectory(at: link(home), withIntermediateDirectories: true) }
            guard renamex_np(side.path, link(home).path, UInt32(RENAME_SWAP)) == 0 else { throw Failure.copy(String(cString: strerror(errno))) }
        } catch {
            // as it was: what this move brought goes (a folder it made, or its files in one that was there)
            if to != nil, !made { for u in created { try? fm.removeItem(at: u) } }
            tidy(home: home)
            throw error as? Failure ?? .copy((error as NSError).localizedDescription)
        }
        tidy(home: home)
    }

    /// Deletes what a move left on the side that isn't in use: after the switch the old copy, before it (a quit halfway)
    /// what was copied. Run at launch and by `move`; a folder on a disk that isn't connected is tried again next time.
    public static func tidy(home: URL = BlurtPaths.home) {
        let fm = FileManager.default
        if linkExists(next(home)) { try? fm.removeItem(at: next(home)) }     // a link goes itself, never what it leads to
        guard let o = json(journal(home)) as? [String: Any], let to = o["to"] as? String else { return }
        let switched = (state(home: home).folder?.path ?? "") == (to.isEmpty ? "" : URL(fileURLWithPath: to).standardizedFileURL.path)
        let gone = switched ? o["old"] as? [String] ?? [] : o["made"] as? Bool == true ? [to] : []
        let left = gone.filter { !remove(URL(fileURLWithPath: $0), using: home) }
        if left.isEmpty { try? fm.removeItem(at: journal(home)) }
        else { save(switched ? ["to": to, "made": false, "old": left] : o, journal(home)) }
    }

    /// Deletes a folder a move is done with: only one named as Blurt names it, or a model's in the Hugging Face cache,
    /// and never the one in use. False: it is on a disk that isn't connected, or couldn't be deleted.
    static func remove(_ u: URL, using home: URL) -> Bool {
        let n = u.lastPathComponent, now = real(link(home))
        guard n == name || n.hasPrefix("models--"), !inside(now, real(u)), !inside(real(u), now) else { return true }
        if missingDisk(u) != nil { return false }
        guard exists(u) else { return true }
        return (try? FileManager.default.removeItem(at: u)) != nil
    }

    // MARK: files

    /// One file: a clone where the disk can make one, else its bytes; under a `.part` name until it is whole. `more`: the
    /// bytes so far; false stops.
    static func copy(_ f: File, _ dest: URL, more: (Int64) -> Bool) throws {
        let part = dest.appendingPathExtension("part"), fm = FileManager.default
        try? fm.removeItem(at: part)
        defer { try? fm.removeItem(at: part) }
        if clonefile(f.from.path, part.path, 0) != 0 {
            let input = try FileHandle(forReadingFrom: f.from)
            defer { try? input.close() }
            guard fm.createFile(atPath: part.path, contents: nil) else { throw Failure.copy(f.to) }
            let out = try FileHandle(forWritingTo: part)
            defer { try? out.close() }
            var n: Int64 = 0
            while true {
                let chunk = try autoreleasepool { try input.read(upToCount: 8 << 20) }
                guard let c = chunk, !c.isEmpty else { break }
                try out.write(contentsOf: c)
                n += Int64(c.count)
                guard more(n) else { throw Failure.cancelled }
            }
            try out.synchronize()           // on the disk, not only on its way there: the old copy is deleted after this
        } else if !more(f.size) { throw Failure.cancelled }
        guard size(part) == f.size, rename(part.path, dest.path) == 0 else { throw Failure.copy(f.to) }
    }

    private static func there(_ f: File, _ target: URL) -> Bool {
        let u = target.appendingPathComponent(f.to)
        return isFile(u) && size(u) == f.size
    }

    /// Every file and link under `d`, by its path in it (links are not followed).
    static func walk(_ d: URL) -> [String] {
        guard let e = FileManager.default.enumerator(atPath: d.path) else { return [] }
        var out: [String] = []
        for case let rel as String in e where e.fileAttributes?[.type] as? FileAttributeType != .typeDirectory { out.append(rel) }
        return out.sorted()
    }

    private static func names(_ d: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).sorted() }
    private static func exists(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }
    private static func linkExists(_ u: URL) -> Bool { var s = stat(); return lstat(u.path, &s) == 0 }
    private static func isDirectory(_ u: URL) -> Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue }
    private static func isFile(_ u: URL) -> Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && !d.boolValue }
    private static func size(_ u: URL) -> Int64 { var s = stat(); return stat(u.path, &s) == 0 ? Int64(s.st_size) : 0 }
    private static func real(_ u: URL) -> URL { u.resolvingSymlinksInPath().standardizedFileURL }
    /// `u` is `d` or in it.
    public static func inside(_ u: URL, _ d: URL) -> Bool { u.path == d.path || u.path.hasPrefix(d.path + "/") }
    private static func json(_ u: URL) -> Any? { (try? Data(contentsOf: u)).flatMap { try? JSONSerialization.jsonObject(with: $0) } }
    private static func save(_ o: [String: Any], _ u: URL) {
        if let d = try? JSONSerialization.data(withJSONObject: o) { FilePrivacy.writePrivate(d, to: u) }
    }
}
