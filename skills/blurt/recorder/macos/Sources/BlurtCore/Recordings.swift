// A recording is always findable, with its state (docs/design/capabilities.md §4; the
// Windows/Linux app's web/apps/desktop/src/recordings.ts says the same): Home's Recent lists every recording, and the
// items' places list the ones with no items to be found by — at the top of the list, where the organising job's row
// was. One recording is one row: its process job (running, failed) is drawn as that row, never as a job row beside it.
//
//   Facts     what the index and the folder say: the session row, whether recording.mp4 is still there
//             (housekeeping deletes organised recordings' videos after a while), the first thing said in it
//             (live/transcript.jsonl, else transcript.json), Save Video Only (meta.json "video_only")
//   state     from its newest process job (record.py take_state's rules): organising while a job runs, failed when the
//             last one failed (until it is dismissed or retried), items once organised, video only, else unorganised
//   actions   what the row offers in that state
//   opens     what a click, a double-click or ↩ does: it shows the recording, and never starts a run
//   place     which recordings an items' place lists
import Foundation

public enum Recordings {
    public struct Facts: Equatable, Sendable {
        public var dir: String, projectID: String, projectName: String?
        public var created: Double?, duration: Double?
        public var itemCount = 0, processed = false, processing = false
        /// recording.mp4, while it is there
        public var video: URL?
        public var firstLine: String?
        public var videoOnly = false

        public init(dir: String, projectID: String, projectName: String? = nil, created: Double? = nil, duration: Double? = nil,
                    itemCount: Int = 0, processed: Bool = false, processing: Bool = false, video: URL? = nil,
                    firstLine: String? = nil, videoOnly: Bool = false) {
            self.dir = dir; self.projectID = projectID; self.projectName = projectName; self.created = created
            self.duration = duration; self.itemCount = itemCount; self.processed = processed; self.processing = processing
            self.video = video; self.firstLine = firstLine; self.videoOnly = videoOnly
        }
        public var url: URL { URL(fileURLWithPath: dir) }
    }

    public enum State: Equatable, Sendable {
        /// a job organises it now (nil: the index says so, no job file seen)
        case organising(job: String?, step: String?)
        /// its newest run failed: the error's code
        case failed(job: String, code: String)
        case items(Int)
        case videoOnly
        case unorganised

        /// "organising" | "failed" | "items" | "video_only" | "unorganised" (tests, the shell channel)
        public var name: String {
            switch self {
            case .organising: return "organising"
            case .failed: return "failed"
            case .items: return "items"
            case .videoOnly: return "video_only"
            case .unorganised: return "unorganised"
            }
        }
        public var job: String? {
            switch self {
            case .organising(let j, _): return j
            case .failed(let j, _): return j
            default: return nil
            }
        }
    }

    public struct Row: Equatable, Sendable {
        public var facts: Facts
        public var state: State
        public var hasItems: Bool { if case .items(let n) = state { return n > 0 } else { return false } }
    }

    // MARK: facts

    /// What a take's folder says, read once while its files stay the same: Home's search looks at every recording there is.
    private struct Folder { var stamp: [Int], duration: Double?, videoOnly: Bool, firstLine: String? }
    private static var folders: [String: Folder] = [:]
    private static let foldersLock = NSLock()

    private static func folder(_ dir: URL) -> Folder {
        let stamp = ["meta.json", "live/transcript.jsonl", "transcript.json"].flatMap { f -> [Int] in
            var st = stat()
            guard stat(dir.appendingPathComponent(f).path, &st) == 0 else { return [0] }
            return [Int(st.st_size), st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec]
        }
        foldersLock.lock(); defer { foldersLock.unlock() }
        if let k = folders[dir.path], k.stamp == stamp { return k }
        let meta = (try? Data(contentsOf: dir.appendingPathComponent("meta.json")))
            .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        let f = Folder(stamp: stamp, duration: meta["duration"] as? Double, videoOnly: meta["video_only"] as? Bool ?? false, firstLine: firstLine(dir))
        folders[dir.path] = f
        return f
    }

    /// How much of a transcript is read first, in bytes.
    static let firstLook = 16 * 1024
    /// The longest first line kept (rows cut it further).
    static let lineMax = 160

    /// The first thing said in a take: the first line with text of live/transcript.jsonl, else the first segment of
    /// transcript.json; whitespace folded.
    public static func firstLine(_ session: URL) -> String? {
        func fold(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        var found: String?
        if let h = try? FileHandle(forReadingFrom: session.appendingPathComponent("live/transcript.jsonl")) {
            defer { try? h.close() }
            // (its beginning is enough, nearly always: an hour's take has a long file, and a search reads every take's)
            var raw = (try? h.read(upToCount: firstLook)) ?? Data()
            func said() -> String? {
                for l in raw.split(separator: 0x0A) {
                    guard let o = (try? JSONSerialization.jsonObject(with: Data(l))) as? [String: Any],
                          let t = (o["text"] as? String).map(fold), !t.isEmpty else { continue }
                    return t
                }
                return nil
            }
            found = said()
            if found == nil, raw.count == firstLook, let rest = try? h.readToEnd() {
                raw += rest
                found = said()
            }
        }
        if found == nil, let d = try? Data(contentsOf: session.appendingPathComponent("transcript.json")),
           let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let segs = o["segments"] as? [[String: Any]] {
            found = segs.lazy.compactMap { ($0["text"] as? String).map(fold) }.first { !$0.isEmpty }
        }
        guard let f = found else { return nil }
        return f.count > lineMax ? String(f.prefix(lineMax)) + "…" : f
    }

    /// An index session row with its folder's facts; nil: not a recording (shots, voice, a legacy session) or the take
    /// being recorded now (`live`).
    public static func facts(_ s: SessionRow, live: URL? = nil) -> Facts? {
        guard s.mode == "video", !s.legacy else { return nil }
        let dir = s.url
        if let l = live, l.standardizedFileURL.path == dir.standardizedFileURL.path { return nil }
        let said = folder(dir)
        let video = dir.appendingPathComponent("recording.mp4")
        return Facts(dir: s.dir, projectID: s.projectID, projectName: s.projectName, created: s.created,
                     duration: s.duration ?? said.duration, itemCount: s.itemCount, processed: s.processed,
                     processing: s.processing, video: FileManager.default.fileExists(atPath: video.path) ? video : nil,
                     firstLine: said.firstLine, videoOnly: said.videoOnly)
    }

    /// The newest `limit` recordings the index knows (nil: all of them).
    public static func load(_ reader: IndexReader, live: URL? = nil, limit: Int? = 40) -> [Facts] {
        let rows = (try? reader.sessions(SessionQuery(limit: limit.map { max(50, $0 * 4) } ?? 0))) ?? []
        return Array(rows.lazy.compactMap { facts($0, live: live) }.prefix(limit ?? .max))
    }

    // MARK: state

    static func samePath(_ a: URL?, _ b: String) -> Bool {
        guard let a else { return false }
        return a.standardizedFileURL.path == URL(fileURLWithPath: b).standardizedFileURL.path
    }

    /// The newest process job that organises this folder.
    public static func job(of dir: String, in jobs: [Job]) -> Job? {
        jobs.filter { $0.type == .process && samePath($0.session, dir) }.max { $0.created < $1.created }
    }

    public static func state(_ f: Facts, jobs: [Job]) -> State { state(f, job: job(of: f.dir, in: jobs)) }

    private static func state(_ f: Facts, job j: Job?) -> State {
        if let j, j.isActive { return .organising(job: j.id, step: j.steps.first { $0.state == .running }?.id) }
        if j == nil, f.processing { return .organising(job: nil, step: nil) }
        if let j, j.state == .failed, !j.dismissed { return .failed(job: j.id, code: j.error?.code ?? "unknown") }
        if j?.state == .done || f.processed || f.itemCount > 0 { return .items(max(f.itemCount, j?.state == .done ? j!.items.count : 0)) }
        return f.videoOnly ? .videoOnly : .unorganised
    }

    public static func rows(_ facts: [Facts], jobs: [Job]) -> [Row] {
        // (the jobs by their folder first: every recording against every job took their paths apart each time)
        var newest: [String: Job] = [:]
        for j in jobs where j.type == .process {
            guard let p = j.session?.standardizedFileURL.path else { continue }
            if let k = newest[p], k.created >= j.created { continue }
            newest[p] = j
        }
        return facts.map { Row(facts: $0, state: state($0, job: newest.isEmpty ? nil : newest[$0.url.standardizedFileURL.path])) }
    }

    // MARK: actions

    public enum Action: String, CaseIterable, Sendable {
        case review, progress, play, reveal, organise, retry, setUpAgent = "set_up_agent", copyRequest = "copy_request", dismiss
    }

    /// What a click, a double-click or ↩ on a row does: a failure's details, its items, how a run is getting on, else the
    /// video (gone: its folder). Never a run of an agent, which costs money: that is its button's and its menu's.
    public static func opens(_ r: Row) -> Action {
        if case .failed = r.state { return .progress }
        return actions(r, agent: nil).first { [.review, .progress, .play, .reveal].contains($0) } ?? .reveal
    }

    /// What a row offers. `agent`: an agent can organise in the background (nil: not known
    /// yet — as if it could).
    public static func actions(_ r: Row, agent: Bool?) -> [Action] {
        let can = agent != false
        let play: [Action] = r.facts.video != nil ? [.play] : []
        // nothing to organise once the video is gone
        let organise: [Action] = r.facts.video == nil ? [] : can ? [.organise] : [.setUpAgent, .copyRequest]
        switch r.state {
        case .organising(let j, _): return (j != nil ? [.progress] : []) + play + [.reveal]
        case .failed: return (can ? [.retry] : [.setUpAgent, .copyRequest]) + play + [.reveal, .progress, .dismiss]
        case .items(let n): return n > 0 ? [.review] + play + [.reveal] : play + organise + [.reveal]
        case .videoOnly, .unorganised: return play + organise + [.reveal]
        }
    }

    /// The one action drawn on the row itself: a failure's way forward, or Organise for one never organised (only with
    /// an agent to do it — without one, Home's Recording row already says how).
    public static func inline(_ r: Row, agent: Bool?) -> Action? {
        let can = agent != false
        if case .failed = r.state { return can ? .retry : .setUpAgent }
        if case .unorganised = r.state, can, r.facts.video != nil { return .organise }
        return nil
    }

    // MARK: places

    public enum Place: Equatable, Sendable {
        case needsYou, inProgress, unassigned, project(String), other
    }

    /// The recordings a place lists, newest first: Needs You and In Progress those under way or failed (In Progress:
    /// under way); Unassigned and a project their own that have no items (with items, the items are where it is).
    public static func listed(_ rows: [Row], in place: Place) -> [Row] {
        rows.filter { r in
            switch (place, r.state) {
            case (.needsYou, .failed), (.needsYou, .organising), (.inProgress, .organising): return true
            case (.unassigned, _): return r.facts.projectID == "inbox" && !r.hasItems
            case (.project(let p), _): return r.facts.projectID == p && !r.hasItems
            default: return false
            }
        }.sorted { ($0.facts.created ?? 0) > ($1.facts.created ?? 0) }
    }

    /// The jobs section beside the recordings: a process job of a listed recording is that recording's row.
    public static func jobsBeside(_ jobs: [Job], _ rows: [Row]) -> [Job] {
        jobs.filter { j in !(j.type == .process && rows.contains { samePath(j.session, $0.facts.dir) }) }
    }

    /// The job error codes whose words are short enough for a row; the rest say only "Didn't finish" there.
    public static let shortWhy: Set<String> = ["no_agent", "auth", "network", "quota", "model", "agent_exit"]
}
