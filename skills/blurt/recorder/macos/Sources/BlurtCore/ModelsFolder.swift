// Settings → Storage → Models folder (docs/design/desktop-app.md §2.3 "模型文件夹"): where the models are, and
// moving them. Only the models: recordings, history and settings stay in $BLURT_HOME.
//
//   the folder   $BLURT_HOME/models, or a link there to `<chosen>/Blurt Models`: every script and the app keep reading
//                $BLURT_HOME/models. The link is the whole setting. One that leads nowhere is a disk that isn't connected
//                (`State.away`); nothing is downloaded or made in its place (model_copies.py).
//   what moves   everything in the models folder. The shared Hugging Face cache stays as it is and keeps being used.
//   where to     an empty folder, always: `Blurt Models`, or `Blurt Models 2`… when that one has anything in it. Only a Mac
//                with no models of its own links to a models folder that is there already, and copies nothing.
//   how          each file is hashed while it is copied, and what was written is read back and compared. After the wait
//                (`beforeSwitch`) the plan is made again and what is new is copied, until nothing is; then the link and the
//                folder change places in one step (renamex_np RENAME_SWAP). Until then the old folder is untouched and in
//                use. A listing or a read that fails stops the move: it is never taken for "nothing there".
//   deleting     one file at a time, only what the journal lists: of the old side what was copied and hasn't changed since,
//                of an undone move what it wrote. Then folders that are empty. Anything else stays. A folder this Mac didn't
//                fill (linked, not copied into) is never emptied: models-folder.json knows the one it did, by the id in it.
//                Nor is one a second Mac linked to (`.blurt-shared` in it).
//   one at a time  run/models-folder.lock is held for a whole move and for each `tidy`.
//   another name   a disk back as "SSD 1": the link follows the folder's id (`relink`: at launch, when a disk connects).
//   cut short    $BLURT_HOME/models-move.json lists each file before it gets its name. `tidy` (at launch) finishes or
//                undoes the move, once the side that stays has every file on the list.
import CryptoKit
import Foundation

public enum ModelsFolder {
    /// The folder made inside the one the user picks.
    public static let name = "Blurt Models"
    /// Room left on the disk beyond what is copied (bytes), as the desktop app's data folder.
    static let margin: Int64 = 200_000_000
    /// In a folder a move filled: {"id"}. Another disk with the same name has another id.
    static let marker = ".blurt-models.json"
    /// In a folder a second Mac uses: no Mac empties it any more.
    static let shared = ".blurt-shared"

    static func link(_ home: URL) -> URL { home.appendingPathComponent("models") }
    static func journal(_ home: URL) -> URL { home.appendingPathComponent("models-move.json") }
    static func remembered(_ home: URL) -> URL { home.appendingPathComponent("models-folder.json") }
    /// Ids: "filled", the folder this Mac's last move filled; "uses", the one it moved to last, at "path".
    static func memory(_ home: URL) -> [String: String] {
        (try? Data(contentsOf: remembered(home))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }
    static func lock(_ home: URL) -> URL { home.appendingPathComponent("run/models-folder.lock") }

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

    /// The Hugging Face cache, as the scripts find it (model_copies.py hf_cache). `env`: what the scripts run with — the
    /// login shell's HF_HOME too: an app opened from Finder doesn't have it, and offered to download a model that is there.
    public static func hub(env: [String: String]) -> URL {
        if let c = env["HF_HUB_CACHE"], !c.isEmpty { return URL(fileURLWithPath: c) }
        let home = env["HF_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/huggingface")
        return home.appendingPathComponent("hub")
    }

    /// The folders other tools keep models in, where a download of Blurt's is refused (model_copies.py own_place).
    public static func others(env: [String: String]) -> [URL] {
        func at(_ key: String, _ rel: String) -> URL {
            env[key].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(rel)
        }
        return [at("BLURT_LMSTUDIO_MODELS", ".lmstudio/models"), at("MODELSCOPE_CACHE", ".cache/modelscope"), hub(env: env)]
    }

    /// Whether something in the models folder is Blurt's to put in the Trash: not through a link (a model or a kind of
    /// models linked in by hand), nor when the models folder itself is linked to one that isn't Blurt's.
    public static func mayTrash(_ u: URL, home: URL = BlurtPaths.home) -> Bool {
        let root = link(home).standardizedFileURL.path, path = u.standardizedFileURL.path
        guard path.hasPrefix(root + "/") else { return false }
        if let f = state(home: home).folder, !isOurName(f), id(f) == nil { return false }
        var c = link(home)
        return path.dropFirst(root.count + 1).split(separator: "/").allSatisfy { c.appendPathComponent(String($0), isDirectory: false); return leads(c) == nil }
    }

    // MARK: the plan (reads the disk, changes nothing)

    public enum Refusal: String, Equatable { case same, inside, others }
    public enum Failure: Error, Equatable { case cancelled, busy, noSpace(needed: Int64, free: Int64), copy(String) }

    /// A file as it was when it was read: written to since, it has another size or time.
    struct Stamp: Codable, Equatable { var size: Int64; var ns: Int64 }
    /// A link as it is, and as it is made in the new folder.
    struct Link: Codable, Equatable { var from: String; var to: String }

    public struct Plan: Equatable {
        /// by place in the models folder ("asr/Qwen3-ASR-1.7B-8bit/config.json")
        var files: [String: Stamp] = [:]
        var links: [String: Link] = [:]
        var folders: [String] = []
        public var bytes: Int64 { files.values.reduce(0) { $0 + $1.size } }
        /// more than what every Blurt brings by itself (the voice detector) and hidden files
        public var hasModels: Bool {
            (Array(files.keys) + Array(links.keys)).contains { $0 != "silero_vad.onnx" && !$0.hasPrefix(".") && !$0.contains("/.") }
        }
    }

    /// Everything in the models folder. Throws when any of it can't be listed.
    public static func plan(home: URL) throws -> Plan {
        let s = state(home: home)
        if s == .standard, !lexists(link(home)) { return Plan() }        // a new Mac
        let from = s.folder ?? link(home), p = try walk(from)
        // an empty folder where models should be isn't one without models (a move that filled it left its id)
        if p.files.isEmpty, p.links.isEmpty, s != .standard, id(from) == nil { throw Failure.copy(from.path) }
        return p
    }

    /// Why the models can't go to the folder the user picked (nil: they can). `picked` nil: the default folder.
    public static func refusal(home: URL, to picked: URL?, others: [URL] = []) -> Refusal? {
        let s = state(home: home)
        guard let picked = picked else { return s == .standard ? .same : nil }
        if s.isAway { return nil }
        let now = s.folder ?? link(home)
        if same(picked, now) { return .same }
        if within(picked, now) { return .inside }
        if others.contains(where: { within(picked, $0) }) { return .others }
        return s.folder != nil && isOurName(now) && !isOurName(picked) && same(picked, now.deletingLastPathComponent()) ? .same : nil
    }

    struct Place: Equatable {
        var folder: URL
        /// a models folder that is there already: only linked to
        var linked = false
        /// it isn't there yet
        var new = true
    }

    /// The folder the models go to for a picked one: the first of `Blurt Models`, `Blurt Models 2`… that isn't there or is
    /// empty; or the models folder that is there, for a Mac without models.
    /// `mine`: the ids of folders this Mac used; one of those is taken before plain `Blurt Models`.
    static func place(_ picked: URL, hasModels: Bool, mine: Set<String> = []) throws -> Place {
        let u = URL(fileURLWithPath: picked.standardizedFileURL.path, isDirectory: false), ours = isOurName(u)
        let dir = ours ? u.deletingLastPathComponent() : u
        let first = ours ? u : dir.appendingPathComponent(name, isDirectory: false)
        if !hasModels, !ours, let f = ((try? names(dir)) ?? []).map({ dir.appendingPathComponent($0, isDirectory: false) })
            .first(where: { isOurName($0) && isRealDirectory($0) && id($0).map(mine.contains) == true }) {
            return Place(folder: f, linked: true, new: false)
        }
        if !hasModels, isRealDirectory(first), try isModelsFolder(first) { return Place(folder: first, linked: true, new: false) }
        for n in 1...999 {
            let c = n == 1 ? first : dir.appendingPathComponent("\(name) \(n)", isDirectory: false)
            if !lexists(c) { return Place(folder: c) }
            if isRealDirectory(c), try names(c).isEmpty { return Place(folder: c, new: false) }
        }
        throw Failure.copy(first.path)
    }

    static func isOurName(_ u: URL) -> Bool {
        u.lastPathComponent.range(of: "^\(name)( [0-9]+)?$", options: .regularExpression) != nil
    }

    /// Something Blurt's setups made: the voice detector, SenseVoice, or a folder of models.
    static func isModelsFolder(_ u: URL) throws -> Bool {
        let n = Set(try names(u))
        return !n.isDisjoint(with: [marker, "silero_vad.onnx", "sensevoice", "asr", "polish"])
    }

    /// The room a move takes there (bytes): nothing for files the disk can clone.
    static func room(_ bytes: Int64, from: URL, to: URL) -> (needed: Int64, free: Int64?) {
        let keys: Set<URLResourceKey> = [.volumeIdentifierKey, .volumeSupportsFileCloningKey]
        let a = try? existing(from).resourceValues(forKeys: keys), b = try? existing(to).resourceValues(forKeys: keys)
        if b?.volumeSupportsFileCloning == true, let x = a?.volumeIdentifier, let y = b?.volumeIdentifier, x.isEqual(y) { return (0, free(to)) }
        return (bytes == 0 ? 0 : bytes + margin, free(to))
    }

    /// Free space for a folder (or where it would be), in bytes. nil: it couldn't be read.
    public static func free(_ u: URL) -> Int64? {
        let v = try? existing(u).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // 0 for "important usage" is what a disk that isn't APFS answers
        return v?.volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? $0 : nil } ?? v?.volumeAvailableCapacity.map(Int64.init)
    }

    private static func existing(_ u: URL) -> URL {
        var d = u
        while !FileManager.default.fileExists(atPath: d.path), d.pathComponents.count > 1 { d.deleteLastPathComponent() }
        return d
    }

    // MARK: the journal

    struct Copied: Codable { var from: Stamp; var to: Stamp }

    struct Move: Codable {
        enum Phase: String, Codable { case copying, switching, switched }
        var id: String
        /// the old folder and the new one; nil: the default folder
        var from: String?
        var to: String?
        /// the folder isn't one that was there (Place.new)
        var made = false
        /// only linked to (Place.linked)
        var linked = false
        /// the old folder may be emptied: the default one, or one this Mac filled
        var empties = false
        var phase = Phase.copying
        /// what was written and compared, and the links made
        var files: [String: Copied] = [:]
        var links: [String: Link] = [:]

        /// Where the new side of the default folder waits for the switch, and the old side ends up after it.
        func side(_ home: URL) -> URL { home.appendingPathComponent(".models-" + id) }
        /// One file at a time, under this name until it is compared.
        func part(_ target: URL) -> URL { target.appendingPathComponent(".blurt-\(id).part") }
    }

    static func moves(_ home: URL) -> [Move] {
        (try? Data(contentsOf: journal(home))).flatMap { try? JSONDecoder().decode([Move].self, from: $0) } ?? []
    }

    static func save(_ m: [Move], _ home: URL) throws {
        if m.isEmpty { unlink(journal(home).path); return }
        guard let d = try? JSONEncoder().encode(m), FilePrivacy.writePrivate(d, to: journal(home)) else { throw Failure.copy(journal(home).lastPathComponent) }
    }

    // MARK: the move

    /// The process ends here (tests): nothing is undone, as after a quit.
    struct Quit: Error {}

    /// Copies the models to the folder the user picked (nil: the default one) and switches to it; the old copy is deleted
    /// last. Blocking, off the main thread. `progress(done, total)` in bytes; `beforeSwitch`: a dictation under way is waited
    /// for and the model servers end (called again when something new had to be copied after it). Throws with the old folder
    /// as it was and still in use.
    public static func move(home: URL, to picked: URL?, progress: @escaping (Int64, Int64) -> Void = { _, _ in },
                            cancelled: @escaping () -> Bool = { false }, beforeSwitch: () -> Void = {}) throws {
        try move(home: home, to: picked, progress: progress, cancelled: cancelled, beforeSwitch: beforeSwitch) { _ in }
    }

    /// `step`: called after each step with its name (tests end the move there).
    static func move(home: URL, to picked: URL?, progress: @escaping (Int64, Int64) -> Void = { _, _ in },
                     cancelled: @escaping () -> Bool = { false }, beforeSwitch: () -> Void = {}, step: @escaping (String) throws -> Void) throws {
        guard let held = try hold(home) else { throw Failure.busy }
        defer { close(held) }
        try? settleAll(home)
        // the old side of a move that never got cleaned up, and its new side is gone: the old one is whole, and back
        if picked == nil, try putBack(home) { return }
        // a folder that can't be reached: nothing to copy, only the link to change — and its models stay on their disk
        let was = state(home: home), pending = moves(home), from = was.folder ?? link(home)
        var m = Move(id: UUID().uuidString.lowercased(), from: was.folder?.path, to: nil)
        var locks: [Int32]?
        func unlock() { locks?.forEach { close($0) }; locks = nil }
        defer { unlock() }
        func wait() throws {
            repeat {
                while downloading(home), !cancelled() { usleep(200_000) }      // it writes into the folder by its name
                beforeSwitch()
                if cancelled() { throw Failure.cancelled }
                locks = downloadLocks(home)         // none can start until the switch
            } while locks == nil
        }
        do {
            let first = was.isAway ? Plan() : try plan(home: home)
            let place = try picked.map { try Self.place($0, hasModels: first.hasModels, mine: Set([memory(home)["uses"], memory(home)["filled"]].compactMap { $0 })) }
            m.to = place?.folder.path
            m.made = place?.new ?? true
            m.linked = place?.linked ?? false
            m.empties = !was.isAway && (was == .standard || (id(from) != nil && id(from) == memory(home)["filled"]))
            let target = place?.folder ?? m.side(home)
            if !m.linked { try fits(first, from: from, target) }
            try save(pending + [m], home)
            try step("journal")
            if m.linked {
                try wait()
                // a model that came in meanwhile would be left behind
                if !was.isAway, try plan(home: home).hasModels { throw Failure.copy(from.path) }
                // what both have (the voice detector) needn't stay here
                for (rel, s) in first.files where stamp(target.appendingPathComponent(rel)) != nil {
                    let a = from.appendingPathComponent(rel), b = target.appendingPathComponent(rel)
                    if let t = stamp(b), try hash(a) == hash(b), stamp(a) == s, stamp(b) == t { m.files[rel] = Copied(from: s, to: t) }
                }
                // the Mac that filled it leaves it full from now on
                if id(target) == nil || id(target) != memory(home)["filled"], !lexists(target.appendingPathComponent(shared)) {
                    try Data().write(to: target.appendingPathComponent(shared), options: .withoutOverwriting)
                }
            } else {
                if m.made { guard mkdir(target.path, 0o755) == 0 else { throw posix(target) } }     // never the disk's own folder
                try step("folder")
                if m.to != nil { try JSONEncoder().encode(["id": m.id]).write(to: target.appendingPathComponent(marker), options: .withoutOverwriting) }
                try step("marker")
                func bring(_ p: Plan) throws -> Bool {
                    try Self.bring(p, from: from, to: target, &m, progress: progress, cancelled: cancelled,
                                   save: { try save(pending + [$0], home) }, step: step)
                }
                if !was.isAway { _ = try bring(first) }
                // what came in while that ran, and during the wait: until a look finds nothing new
                for round in 0... {
                    try wait()
                    try step("waited")
                    guard state(home: home) == was else { throw Failure.copy(from.path) }
                    if was.isAway { break }
                    if try !bring(plan(home: home)) { break }
                    if round == 4 { throw Failure.copy(from.path) }         // it keeps changing
                    unlock()
                }
                guard m.to == nil || id(target) == m.id, m.files.allSatisfy({ stamp(target.appendingPathComponent($0.key)) == $0.value.to }),
                      m.links.allSatisfy({ leads(target.appendingPathComponent($0.key)) == $0.value.to }) else { throw Failure.copy(target.path) }
            }
            if cancelled() { throw Failure.cancelled }
            guard m.to == nil || isRealDirectory(target) else { throw Failure.copy(target.path) }
            // names and folders on the disk too, before anything of the old side goes
            guard m.to == nil || m.linked || sync_volume_np(target.path, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT) == 0 else { throw posix(target) }
            m.phase = .switching
            try save(pending + [m], home)
            try step("switching")
            if m.to != nil { guard symlink(target.path, m.side(home).path) == 0 else { throw posix(target) } }
            try step("link")
            if !lexists(link(home)) { guard mkdir(link(home).path, 0o755) == 0 else { throw posix(link(home)) } }
            guard renamex_np(m.side(home).path, link(home).path, UInt32(RENAME_SWAP)) == 0 else { throw posix(link(home)) }
            try step("switched")
        } catch {
            if error is Quit { throw error }
            if let left = try? settle(m, home) { try? save(pending + (left ? [] : [m]), home) }
            throw failure(error, m, from)
        }
        m.phase = .switched
        try? save(pending + [m], home)          // not written: `settle` sees it by where the link leads
        try step("saved")
        do { try settleAll(home, step: step) } catch { if error is Quit { throw error } }       // the next launch does it
    }

    /// Room, and names the disk can tell apart: two that differ only in case are one file on most disks.
    private static func fits(_ p: Plan, from: URL, _ target: URL) throws {
        let r = room(p.bytes, from: from, to: target)
        if let free = r.free, r.needed > free { throw Failure.noSpace(needed: r.needed, free: free) }
        guard (try? existing(target).resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?.volumeSupportsCaseSensitiveNames != true else { return }
        if let two = sameButForCase(Array(p.files.keys) + Array(p.links.keys)) { throw Failure.copy(two) }
    }

    /// A file or folder whose name another one has in other letters ("asr/qwen" next to "asr/Qwen").
    static func sameButForCase(_ rels: [String]) -> String? {
        var seen: [String: String] = [:]
        for rel in rels.sorted() {
            var path = ""
            for c in rel.split(separator: "/") {
                path += path.isEmpty ? String(c) : "/" + c
                let key = path.precomposedStringWithCanonicalMapping.lowercased()
                if let other = seen[key], other != path { return path }
                seen[key] = path
            }
        }
        return nil
    }

    /// Brings the target to `p`: copies what is new or changed, takes back what is gone. True: there was something to do.
    private static func bring(_ p: Plan, from: URL, to target: URL, _ m: inout Move, progress: (Int64, Int64) -> Void,
                              cancelled: () -> Bool, save: (Move) throws -> Void, step: (String) throws -> Void) throws -> Bool {
        var changed = false
        for (rel, c) in m.files where p.files[rel] != c.from {
            changed = true
            if stamp(target.appendingPathComponent(rel)) == c.to { unlink(target.appendingPathComponent(rel).path) }
            m.files[rel] = nil
        }
        for (rel, l) in m.links where p.links[rel] != l {
            changed = true
            if leads(target.appendingPathComponent(rel)) == l.to { unlink(target.appendingPathComponent(rel).path) }
            m.links[rel] = nil
        }
        var done = m.files.values.reduce(Int64(0)) { $0 + $1.from.size }
        for (rel, s) in p.files.sorted(by: { $0.key < $1.key }) where m.files[rel] == nil {
            changed = true
            // on the folder this move made, not on what is at its path once the disk is gone
            guard m.to == nil || id(target) == m.id else { throw Failure.copy(target.path) }
            let dest = target.appendingPathComponent(rel), part = m.part(target), source = from.appendingPathComponent(rel)
            try folders(rel, in: target)
            guard !lexists(dest) else { throw Failure.copy(rel) }
            guard try copy(source, part, s, more: { progress(done + $0, max(p.bytes, done + $0)); return !cancelled() }) else {
                unlink(part.path)           // it changed while it was read: the next look copies it
                continue
            }
            try step("part \(rel)")
            guard let t = stamp(part) else { throw posix(part) }
            m.files[rel] = Copied(from: s, to: t)
            try save(m)
            try step("listed \(rel)")
            guard renamex_np(part.path, dest.path, UInt32(RENAME_EXCL)) == 0
                    || (errno == ENOTSUP && !lexists(dest) && rename(part.path, dest.path) == 0) else { throw posix(dest) }
            try step("copied \(rel)")
            done += s.size
            progress(done, max(p.bytes, done))
        }
        for (rel, l) in p.links.sorted(by: { $0.key < $1.key }) where m.links[rel] == nil {
            changed = true
            let dest = target.appendingPathComponent(rel)
            try folders(rel, in: target)
            guard !lexists(dest) else { throw Failure.copy(rel) }
            m.links[rel] = l
            try save(m)
            guard symlink(l.to, dest.path) == 0 else { throw posix(dest) }
            try step("link \(rel)")
        }
        return changed
    }

    /// The folders `rel` is in, made one by one in `target` (never `target` itself, nor through a link).
    private static func folders(_ rel: String, in target: URL) throws {
        var d = target
        for c in rel.split(separator: "/").dropLast() {
            d.appendPathComponent(String(c), isDirectory: false)
            guard mkdir(d.path, 0o755) == 0 || (errno == EEXIST && isRealDirectory(d)) else { throw posix(d) }
        }
    }

    /// One file, under its `.part` name: a clone where the disk can make one, else its bytes; hashed on the way, then read
    /// back from the disk and compared. False: the source changed meanwhile. `more`: the bytes so far; false stops.
    static func copy(_ source: URL, _ part: URL, _ was: Stamp, more: (Int64) -> Bool) throws -> Bool {
        unlink(part.path)
        let input = try reader(source)
        defer { try? input.close() }
        let cloned = clonefile(source.path, part.path, UInt32(CLONE_NOFOLLOW)) == 0
        var out: FileHandle?
        if !cloned {
            let fd = open(part.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
            guard fd >= 0 else { throw posix(part) }
            out = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            _ = fcntl(fd, F_NOCACHE, 1)         // so that reading it back reads the disk
        }
        // reading back takes about as long as copying: each is half of the file's bytes on the bar
        let a = try hash(input, write: out) { more($0 / 2) }
        if let o = out {
            // on the disk, not only on its way there: the old copy is deleted after this
            if fcntl(o.fileDescriptor, F_FULLFSYNC) != 0 { try o.synchronize() }
            try o.close()
        }
        let written = try reader(part)
        defer { try? written.close() }
        _ = fcntl(written.fileDescriptor, F_NOCACHE, 1)
        let b = try hash(written, write: nil) { more(was.size / 2 + $0 / 2) }
        guard stamp(source) == was else { return false }
        guard a == b, stamp(part)?.size == was.size else { throw Failure.copy(part.lastPathComponent) }
        return true
    }

    private static func reader(_ u: URL) throws -> FileHandle {
        let fd = open(u.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw posix(u) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    private static func hash(_ f: FileHandle, write out: FileHandle?, more: (Int64) -> Bool = { _ in true }) throws -> Data {
        var h = SHA256(), n: Int64 = 0
        while true {
            let c = try autoreleasepool { () -> Int in
                guard let c = try f.read(upToCount: 8 << 20), !c.isEmpty else { return 0 }
                h.update(data: c)
                try out?.write(contentsOf: c)
                return c.count
            }
            if c == 0 { return Data(h.finalize()) }
            n += Int64(c)
            guard more(n) else { throw Failure.cancelled }
        }
    }
    private static func hash(_ u: URL) throws -> Data { let f = try reader(u); defer { try? f.close() }; return try hash(f, write: nil) }

    // MARK: downloads (each holds $BLURT_HOME/run/download-….lock: _common.download_lock)

    /// The locks of every download so far, held; nil when a download runs.
    private static func downloadLocks(_ home: URL) -> [Int32]? {
        let run = home.appendingPathComponent("run")
        var held: [Int32] = []
        for n in (try? names(run)) ?? [] where n.hasPrefix("download-") && n.hasSuffix(".lock") {
            let fd = open(run.appendingPathComponent(n).path, O_RDONLY | O_CLOEXEC)
            guard fd >= 0 else { continue }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { held.forEach { close($0) }; close(fd); return nil }
            held.append(fd)
        }
        return held
    }

    /// A model comes down now, whoever asked for it (Settings, the voice sheet, an agent's setup).
    public static func downloading(_ home: URL = BlurtPaths.home) -> Bool {
        guard let l = downloadLocks(home) else { return true }
        l.forEach { close($0) }
        return false
    }

    // MARK: afterwards

    /// Finishes or undoes what a move left: after the switch the old copy is deleted, before it what was copied. Run at
    /// launch, when a disk is connected and by `move`. What can't be done yet (a disk that isn't there) stays on the list.
    public static func tidy(home: URL = BlurtPaths.home, volumes: [URL]? = nil, in base: String = "/Volumes") {
        guard let held = try? hold(home) else { return }
        defer { close(held) }
        relink(home, volumes ?? FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? [], in: base)
        try? settleAll(home)
    }

    /// One Blurt at a time: another one's clean-up would undo a move under way. nil: it is taken.
    private static func hold(_ home: URL) throws -> Int32? {
        try? FileManager.default.createDirectory(at: lock(home).deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(lock(home).path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.copy(lock(home).path) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
        close(fd)
        return nil
    }

    /// The disk is back under another name: the link follows the folder's id, at the same place on the disk that has it.
    /// Only when one disk does.
    private static func relink(_ home: URL, _ volumes: [URL], in base: String) {
        guard let was = state(home: home).folder, let mine = memory(home)["uses"], memory(home)["path"] == was.path, was.path.hasPrefix(base + "/"), id(was) != mine else { return }
        let place = was.path.dropFirst(base.count + 1).split(separator: "/").dropFirst().joined(separator: "/")
        let here = volumes.map { URL(fileURLWithPath: $0.standardizedFileURL.path).appendingPathComponent(place, isDirectory: false) }
            .filter { isRealDirectory($0) && id($0) == mine }
        guard here.count == 1, let now = here.first else { return }
        let new = home.appendingPathComponent(".models-" + UUID().uuidString.lowercased())
        guard symlink(now.path, new.path) == 0 else { return }
        guard rename(new.path, link(home).path) == 0 else { unlink(new.path); return }
        var known = memory(home)
        known["path"] = now.path
        if let d = try? JSONEncoder().encode(known) { FilePrivacy.writePrivate(d, to: remembered(home)) }
        // what was still to do for that folder
        try? save(moves(home).map { var m = $0; if m.to == was.path { m.to = now.path }; if m.from == was.path { m.from = now.path }; return m }, home)
    }

    /// Use Default after a quit right after the switch, with the new disk gone: the default folder as it was, when it is
    /// all still there. False: there is none.
    private static func putBack(_ home: URL) throws -> Bool {
        let was = state(home: home), all = moves(home)
        guard was.isAway, let m = all.last(where: { $0.from == nil && $0.to == was.folder?.path && $0.phase != .copying && !$0.linked }) else { return false }
        let side = m.side(home)
        guard isRealDirectory(side), m.files.allSatisfy({ stamp(side.appendingPathComponent($0.key)) == $0.value.from }) else { return false }
        guard renamex_np(side.path, link(home).path, UInt32(RENAME_SWAP)) == 0 else { throw posix(link(home)) }
        unlink(side.path)           // the link now
        try? save(all.filter { $0.id != m.id }, home)
        return true
    }

    private static func settleAll(_ home: URL, step: (String) throws -> Void = { _ in }) throws {
        let all = moves(home)
        guard !all.isEmpty else { return }
        var left: [Move] = []
        for m in all where try !settle(m, home, step: step) { left.append(m) }
        try save(left, home)
    }

    /// True: nothing is left to do for this move.
    private static func settle(_ m: Move, _ home: URL, step: (String) throws -> Void = { _ in }) throws -> Bool {
        let now = state(home: home), side = m.side(home)
        let switched = m.phase == .switched || (m.phase == .switching && now.folder?.path == m.to)
        let old = m.from.map { URL(fileURLWithPath: $0, isDirectory: false) }, new = m.to.map { URL(fileURLWithPath: $0, isDirectory: false) }
        if switched {
            // which folder this Mac filled (never one it only linked to)
            if now.folder?.path == m.to {
                var known = memory(home)
                if let n = new, isDirectory(n) { known["uses"] = id(n); known["path"] = n.path }
                if m.to != nil, !m.linked { known["filled"] = m.id }
                if known != memory(home) { FilePrivacy.writePrivate(try JSONEncoder().encode(known), to: remembered(home)) }
            }
            if leads(side) != nil { unlink(side.path) }                  // the link the default folder took the place of
            guard m.empties, !lexists((old ?? side).appendingPathComponent(shared)) else { return true }
            let gone = old ?? side
            guard lexists(gone) else { return lexists(gone.deletingLastPathComponent()) }     // gone, or its disk is
            guard isRealDirectory(gone), !same(gone, link(home)) else { return true }
            guard m.linked || m.to == nil || new.flatMap(id) == m.id, m.files.allSatisfy({ kept($0.value.to, at: (new ?? link(home)).appendingPathComponent($0.key)) }) else { return false }
            try empty(gone, files: m.files.mapValues(\.from), links: m.links.mapValues(\.from), id: id(gone), step: step)
            // what wasn't on the list stays, where it can be found
            if old == nil { keep(side, home) }
            return true
        }
        let target = new ?? side
        if new != nil, leads(side) != nil { unlink(side.path) }          // a link goes itself, never what it leads to
        guard !m.linked else { return true }
        guard lexists(target) else { return lexists(target.deletingLastPathComponent()) }
        guard isRealDirectory(target), !same(target, link(home)) else { return true }
        // not the folder this move made (only an empty one is, before it got its id)
        if m.to != nil, id(target) != m.id { if m.made { rmdir(target.path) }; return true }
        let source = old ?? link(home)
        guard isDirectory(source) || lexists(source.deletingLastPathComponent()) else { return false }        // its disk isn't here
        // a copy whose source is gone or changed is the only one of its kind: it stays
        let twice = m.files.filter { stamp(source.appendingPathComponent($0.key)) == $0.value.from }
        if stamp(m.part(target)) != nil { unlink(m.part(target).path) }
        try empty(target, files: twice.mapValues(\.to), links: m.links.mapValues(\.to), id: m.id, itself: m.made, step: step)
        if new == nil { keep(side, home) }
        return true
    }

    /// What a clean-up left of the default folder's other side, under a name that is seen.
    private static func keep(_ side: URL, _ home: URL) {
        guard lexists(side), let k = (1...999).lazy.map({ home.appendingPathComponent($0 == 1 ? "models-old" : "models-old \($0)") }).first(where: { !lexists($0) })
        else { return }
        rename(side.path, k.path)
    }

    /// Deletes these files, each only while it is what was copied, and then folders that are empty.
    private static func empty(_ d: URL, files: [String: Stamp], links: [String: String], id mine: String?, itself: Bool = true,
                              step: (String) throws -> Void) throws {
        for (rel, s) in files.sorted(by: { $0.key < $1.key }) where stamp(d.appendingPathComponent(rel)) == s {
            unlink(d.appendingPathComponent(rel).path)
            try step("deleted \(rel)")
        }
        for (rel, to) in links where leads(d.appendingPathComponent(rel)) == to { unlink(d.appendingPathComponent(rel).path) }
        // rmdir takes only an empty folder
        for f in ((try? walk(d))?.folders ?? []).sorted(by: >) { rmdir(d.appendingPathComponent(f).path) }
        if let mine = mine, id(d) == mine, (try? names(d)) == [marker] { unlink(d.appendingPathComponent(marker).path) }
        if itself { rmdir(d.path) }
        try step("emptied")
    }

    /// The file is there: as it was, or written again since.
    private static func kept(_ s: Stamp, at u: URL) -> Bool { stamp(u).map { $0 == s || $0.ns > s.ns } ?? false }

    /// The id of the folder a move filled.
    private static func id(_ d: URL) -> String? {
        (try? Data(contentsOf: d.appendingPathComponent(marker))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }?["id"]
    }

    private static func posix(_ u: URL) -> Error {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "\(u.lastPathComponent): \(String(cString: strerror(errno)))"])
    }

    private static func failure(_ error: Error, _ m: Move, _ from: URL) -> Failure {
        if let f = error as? Failure { return f }
        let e = error as NSError, under = e.userInfo[NSUnderlyingErrorKey] as? NSError
        if e.code == NSFileWriteOutOfSpaceError && e.domain == NSCocoaErrorDomain || [e, under].contains(where: { $0?.domain == NSPOSIXErrorDomain && $0?.code == Int(ENOSPC) }) {
            let bytes = (try? walk(from))?.bytes ?? 0
            return .noSpace(needed: bytes + margin, free: m.to.flatMap { free(URL(fileURLWithPath: $0)) } ?? 0)
        }
        return .copy(e.localizedDescription)
    }

    // MARK: files

    /// Every file, link and folder under `d`, by its path in it (links are not followed). Throws when a folder can't be listed.
    static func walk(_ d: URL) throws -> Plan {
        var p = Plan()
        func list(_ rel: String) throws {
            let all = try names(rel.isEmpty ? d : d.appendingPathComponent(rel)), here = Set(all)
            for n in all where !(rel.isEmpty && [marker, shared].contains(n)) && !(n.hasPrefix("._") && here.contains(String(n.dropFirst(2)))) {
                // ("._x" next to "x" is x's own metadata on a disk that isn't APFS)
                let path = rel.isEmpty ? n : rel + "/" + n, u = d.appendingPathComponent(path)
                var s = stat()
                guard lstat(u.path, &s) == 0 else {
                    if errno == ENOENT { continue }             // a server's temporary file, gone since the listing
                    throw posix(u)
                }
                switch s.st_mode & S_IFMT {
                case S_IFDIR: p.folders.append(path); try list(path)
                case S_IFREG: p.files[path] = stamp(s)
                case S_IFLNK:
                    guard let to = leads(u) else { throw posix(u) }
                    p.links[path] = Link(from: to, to: carried(to, at: path, in: d))
                default: break
                }
            }
        }
        try list("")
        return p
    }

    /// Where a link leads once its folder has moved: a model linked in by hand by its full path, one inside the folder
    /// from where it is.
    private static func carried(_ to: String, at rel: String, in d: URL) -> String {
        let t = URL(fileURLWithPath: to, relativeTo: d.appendingPathComponent(rel).deletingLastPathComponent()).standardizedFileURL.path
        let root = d.standardizedFileURL.path
        guard t.hasPrefix(root + "/") else { return to.hasPrefix("/") ? to : t }
        return String(repeating: "../", count: rel.split(separator: "/").count - 1) + t.dropFirst(root.count + 1)
    }

    private static func names(_ d: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: d.path).sorted() }
    private static func leads(_ u: URL) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: u.path) }
    private static func lexists(_ u: URL) -> Bool { var s = stat(); return lstat(u.path, &s) == 0 }
    private static func isDirectory(_ u: URL) -> Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue }
    private static func isRealDirectory(_ u: URL) -> Bool { var s = stat(); return lstat(u.path, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR }
    private static func stamp(_ s: stat) -> Stamp { Stamp(size: Int64(s.st_size), ns: Int64(s.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(s.st_mtimespec.tv_nsec)) }
    /// nil: no file there (a link is none)
    static func stamp(_ u: URL) -> Stamp? { var s = stat(); return lstat(u.path, &s) == 0 && s.st_mode & S_IFMT == S_IFREG ? stamp(s) : nil }

    /// The same folder, whatever it is called (links, other letters).
    private static func same(_ a: URL, _ b: URL) -> Bool {
        var x = stat(), y = stat()
        return stat(a.path, &x) == 0 && stat(b.path, &y) == 0 && x.st_dev == y.st_dev && x.st_ino == y.st_ino
    }
    private static func within(_ u: URL, _ d: URL) -> Bool {
        var c = u.resolvingSymlinksInPath()
        while c.pathComponents.count > 1 { if same(c, d) { return true }; c.deleteLastPathComponent() }
        return false
    }
    /// `u` is `d` or in it.
    public static func inside(_ u: URL, _ d: URL) -> Bool { u.path == d.path || u.path.hasPrefix(d.path + "/") }
}
