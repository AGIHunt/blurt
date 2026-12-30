// Coding agents through agents.py (contract C5): the app only runs the argv / url `agents.py command` returns, with
// the login-shell environment. Nothing here builds an agent command line itself — agents.json is the one source.
//
//   Agents.shared.detect()                 → agents.py detect: order, pick, per-agent state / why / fix
//   Agents.shared.command(id, mode, …)     → agents.py command: argv (headless)
//   Agents.shared.install(id, dryRun:)     → agents.py install [--dry-run] (always with the caller's full environment:
//                                            CODEX_HOME / CLAUDE_CONFIG_DIR / KIMI_CODE_HOME decide which config is written)
// Handing items to an agent is copying a hand-off instruction into the user's own agent (handoff.py); the background
// `-p` fix runs are gone. Headless commands remain for processing recordings (AgentHub) and the Settings test run.
// The app sets `SkillCLI.shared.environment` (its agentEnvironment()) at launch.
import Foundation

// MARK: - Running the skill's scripts

/// One finished script call.
public struct CLIResult {
    public var status: Int32
    public var stdout: Data
    public var stderr: String
    public var ok: Bool { status == 0 }
    /// stdout's last JSON object line (the C2/C5 CLIs print one line; transcribe.py models prints pretty JSON)
    public var json: [String: Any]? {
        if let o = try? JSONSerialization.jsonObject(with: stdout) as? [String: Any] { return o }
        let text = String(decoding: stdout, as: UTF8.self)
        for line in text.split(separator: "\n").reversed() where line.hasPrefix("{") {
            if let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] { return o }
        }
        return nil
    }
    public func decode<T: Decodable>(_ t: T.Type) -> T? {
        if let v = try? JSONDecoder().decode(t, from: stdout) { return v }
        let text = String(decoding: stdout, as: UTF8.self)
        for line in text.split(separator: "\n").reversed() where line.hasPrefix("{") {
            if let v = try? JSONDecoder().decode(t, from: Data(line.utf8)) { return v }
        }
        return nil
    }
    /// {"ok": false, "error": …} from stdout, else the tail of stderr
    public var errorText: String {
        if let e = json?["error"] as? String { return e }
        let e = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return e.isEmpty ? "exit \(status)" : String(e.suffix(600))
    }
}

/// The skill's Python CLIs through uv: WP4's ScriptRunner for plain calls. Calls that need extra packages
/// (`uv run --with mlx-whisper …`), extra or replaced environment (BLURT_HF_MIRROR, agents.py install's full env) or
/// separate stdout / stderr streams (download progress) start `uv run -q [--with X] <script>` here, in the same
/// ShellEnv environment.
public final class SkillCLI {
    public static let shared = SkillCLI()

    /// The environment for every child (ShellEnv's login-shell environment unless replaced).
    public var environment: () -> [String: String] = { ShellEnv.agentEnvironment() }

    public init() {}

    /// uv on the user's PATH, else ~/.blurt/bin/uv (WP4's lookup).
    public var uvPath: String? { ScriptRunner.shared.uvPath }

    public func scriptURL(_ script: String) -> URL {
        script.hasPrefix("/") ? URL(fileURLWithPath: script) : BlurtPaths.scripts.appendingPathComponent(script)
    }

    /// Never throws for a non-zero exit: the CLIs report errors as JSON on stdout. Throws when uv or the script is
    /// missing, or on timeout.
    public func run(_ script: String, _ args: [String], stdin: Data? = nil, with packages: [String] = [],
                    env extra: [String: String] = [:], timeout: TimeInterval = 60) async throws -> CLIResult {
        if packages.isEmpty, extra.isEmpty, self === SkillCLI.shared {
            do {
                let out = try await ScriptRunner.shared.run(script, args, stdin: stdin, timeout: timeout)
                return CLIResult(status: 0, stdout: out, stderr: "")
            } catch ScriptError.failed(let status, let out, let err) {
                return CLIResult(status: status, stdout: out, stderr: err)
            }
        }
        let p = try makeProcess(script, args, with: packages, env: extra)
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global().async {
                let outPipe = Pipe(), errPipe = Pipe()
                p.standardOutput = outPipe
                p.standardError = errPipe
                if stdin != nil { p.standardInput = Pipe() } else { p.standardInput = FileHandle.nullDevice }
                do { try p.run() } catch { cont.resume(throwing: error); return }
                if let s = stdin, let inPipe = p.standardInput as? Pipe {
                    inPipe.fileHandleForWriting.write(s)
                    try? inPipe.fileHandleForWriting.close()
                }
                var out = Data(), err = Data()
                let lock = NSLock()
                let g = DispatchGroup()
                for (pipe, isOut) in [(outPipe, true), (errPipe, false)] {
                    g.enter()
                    DispatchQueue.global().async {
                        while true {
                            let c = pipe.fileHandleForReading.availableData
                            if c.isEmpty { break }
                            lock.lock(); if isOut { out.append(c) } else { err.append(c) }; lock.unlock()
                        }
                        g.leave()
                    }
                }
                let deadline = Date().addingTimeInterval(timeout)
                while p.isRunning && Date() < deadline { usleep(20_000) }
                if p.isRunning {
                    p.terminate()
                    cont.resume(throwing: ScriptError.timeout(timeout))
                    return
                }
                _ = g.wait(timeout: .now() + 2)
                lock.lock(); defer { lock.unlock() }
                cont.resume(returning: CLIResult(status: p.terminationStatus, stdout: out, stderr: String(decoding: err, as: UTF8.self)))
            }
        }
    }

    /// A read that needs nothing from the network (the model lists Settings and the first run show): offline first.
    /// `uv run` asks PyPI about the script's packages again whenever its index cache has expired, and from a network
    /// where PyPI is slow or a proxy hangs that took the whole timeout — "Reading the speech models took too long" on a
    /// Mac where everything was already installed. With UV_OFFLINE=1 the cached packages are used as they are (0.2 s);
    /// only when that fails (nothing cached yet: the first use ever) does it run again online, as before.
    public func read(_ script: String, _ args: [String], timeout: TimeInterval = 60) async throws -> CLIResult {
        let env = ScriptRunner.extraEnvironment().merging(["BLURT_LANG": Loc.language.hasPrefix("zh") ? "zh" : "en",
                                                           "UV_OFFLINE": "1"]) { _, mine in mine }
        if let r = try? await run(script, args, env: env, timeout: min(timeout, SkillCLI.offlineReadTimeout)), r.ok { return r }
        return try await run(script, args, timeout: timeout)
    }

    /// How long the offline try of `read` may take: it touches no network, so longer than this is a stuck tool.
    public static var offlineReadTimeout: TimeInterval = 30

    /// A long-running script: stdout and stderr lines (on the main queue), then the exit status (main queue).
    @discardableResult
    public func spawn(_ script: String, _ args: [String], with packages: [String] = [], env extra: [String: String] = [:],
                      onLine: @escaping (String, Bool) -> Void, onExit: @escaping (Int32) -> Void) throws -> Process {
        let p = try makeProcess(script, args, with: packages, env: extra)
        p.standardInput = FileHandle.nullDevice
        streamLines(p, onLine: onLine)
        p.terminationHandler = { pr in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { onExit(pr.terminationStatus) }   // let the last lines land
        }
        try p.run()
        return p
    }

    func makeProcess(_ script: String, _ args: [String], with packages: [String], env extra: [String: String]) throws -> Process {
        guard let uv = uvPath else { throw ScriptError.uvMissing }
        let url = scriptURL(script)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ScriptError.scriptMissing(url.path) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: uv)
        p.arguments = ["run", "-q"] + packages.flatMap { ["--with", $0] } + [url.path] + args
        p.environment = ScriptPython.environment(environment()).merging(extra) { _, new in new }
        return p
    }
}

/// stdout/stderr of `p` as lines on the main queue (bool = from stderr). Call before p.run().
public func streamLines(_ p: Process, onLine: @escaping (String, Bool) -> Void) {
    for isErr in [false, true] {
        let pipe = Pipe()
        if isErr { p.standardError = pipe } else { p.standardOutput = pipe }
        var buf = Data()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil; if !buf.isEmpty { let s = String(decoding: buf, as: UTF8.self); buf = Data(); DispatchQueue.main.async { onLine(s, isErr) } }; return }
            buf.append(chunk)
            // progress bars use \r; treat it as a line end too
            while let i = buf.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                let line = String(decoding: buf[buf.startIndex..<i], as: UTF8.self)
                buf.removeSubrange(buf.startIndex...i)
                if !line.isEmpty { DispatchQueue.main.async { onLine(line, isErr) } }
            }
        }
    }
}

// MARK: - C5 rows

/// One row of `agents.py detect` (C5).
public struct AgentStatus: Decodable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var installed: Bool
    public var version: String?
    public var login: String          // ok | logged_out | unknown | n/a
    public var path: String?
    public var state: String          // ready | configured | logged_out | unknown | not_installed
    public var why: String
    public var fix: String
    public var headless: Bool
    /// "Use Blurt in your agent" (v1.0.26): its own config folder, its app (both nil when not found), whether either is
    /// here, whether Blurt is set up in it (files say so), when its MCP client last started the blurt server, the
    /// state that sums these up (connected | linked | found | missing), whether it is listed for Connect, which
    /// edition (WorkBuddy 国内版 / 国际版), and whether the user added it.
    public var home: String?
    public var app: String?
    public var found: Bool
    public var linked: Bool
    public var lastSeen: Double?
    public var conn: String
    public var connect: Bool
    public var edition: String?
    public var custom: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, installed, version, login, path, state, why, fix, headless, home, app, found, linked, conn, connect,
             edition, custom
        case lastSeen = "last_seen"
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        installed = try c.decodeIfPresent(Bool.self, forKey: .installed) ?? false
        version = try c.decodeIfPresent(String.self, forKey: .version)
        login = try c.decodeIfPresent(String.self, forKey: .login) ?? "unknown"
        path = try c.decodeIfPresent(String.self, forKey: .path)
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? (installed ? "unknown" : "not_installed")
        why = try c.decodeIfPresent(String.self, forKey: .why) ?? ""
        fix = try c.decodeIfPresent(String.self, forKey: .fix) ?? ""
        headless = try c.decodeIfPresent(Bool.self, forKey: .headless) ?? true
        home = try c.decodeIfPresent(String.self, forKey: .home)
        app = try c.decodeIfPresent(String.self, forKey: .app)
        found = try c.decodeIfPresent(Bool.self, forKey: .found) ?? installed
        linked = try c.decodeIfPresent(Bool.self, forKey: .linked) ?? false
        lastSeen = try c.decodeIfPresent(Double.self, forKey: .lastSeen)
        conn = try c.decodeIfPresent(String.self, forKey: .conn) ?? (lastSeen != nil ? "connected" : linked ? "linked" : found ? "found" : "missing")
        connect = try c.decodeIfPresent(Bool.self, forKey: .connect) ?? true
        edition = try c.decodeIfPresent(String.self, forKey: .edition)
        custom = try c.decodeIfPresent(Bool.self, forKey: .custom) ?? false
    }
    public init(id: String, name: String, installed: Bool, state: String) {
        self.id = id; self.name = name; self.installed = installed; self.state = state
        version = nil; login = "unknown"; path = nil; why = ""; fix = ""; headless = true
        home = nil; app = nil; found = installed; linked = false; lastSeen = nil; conn = installed ? "found" : "missing"
        connect = true; edition = nil; custom = false
    }
    /// can run (or at least be tried) headless
    public var usable: Bool { headless && ["ready", "configured", "unknown"].contains(state) }
}

/// `agents.py detect`
public struct AgentDetect: Decodable {
    public var order: [String]
    public var pick: String?
    public var agents: [AgentStatus]
}

/// `agents.py models ID`
public struct AgentModels: Decodable {
    public struct Model: Decodable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var description: String
        public var cheap: Bool
    }
    /// model / effort: the cards kind (v0.8's one setting); recording / cards: each kind (ProcessingSpec)
    public struct Processing: Decodable {
        public struct Kind: Decodable { public var model: String?; public var effort: String? }
        public var model: String?; public var effort: String?
        public var recording: Kind?; public var cards: Kind?
    }
    public var id: String
    public var models: [Model]
    public var cheapest: String?
    public var cliDefault: String?
    public var efforts: [String]
    public var processing: Processing?

    enum CodingKeys: String, CodingKey { case id, models, cheapest, efforts, processing, cliDefault = "cli_default" }

    /// A model's name from the agent's own list (nil when it isn't listed: the caller says "default", not the id).
    public func name(_ id: String?) -> String? { id.flatMap { i in models.first { $0.id == i }?.name } }
}

/// `agents.py manual`
public struct AgentManual: Decodable {
    public var skill: String
    public var skillOK: Bool
    public var server: String
    public var command: String
    public var args: [String]
    public var mcpJSON: String
    public var prompt: String
    enum CodingKeys: String, CodingKey {
        case skill, server, command, args, prompt
        case skillOK = "skill_ok", mcpJSON = "mcp_json"
    }
}

/// `agents.py command`
public struct AgentCommand: Decodable {
    public var id: String
    public var mode: String
    public var argv: [String]?
    public var cwd: String
    public var env: [String: String]
    public var events: String?
    public var retryExit: Int?

    enum CodingKeys: String, CodingKey {
        case id, mode, argv, cwd, env, events
        case retryExit = "retry_exit"
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? ""
        argv = try c.decodeIfPresent([String].self, forKey: .argv)
        cwd = try c.decodeIfPresent(String.self, forKey: .cwd) ?? ""
        env = try c.decodeIfPresent([String: String].self, forKey: .env) ?? [:]
        events = try c.decodeIfPresent(String.self, forKey: .events)
        retryExit = try c.decodeIfPresent(Int.self, forKey: .retryExit)
    }
}

/// One entry of `agents.py install` → changes
public struct InstallChange: Decodable, Hashable {
    public var action: String         // symlink | exists | conflict | run | json_merge | toml_set | error | manual
    public var path: String?
    public var target: String?
    public var pointsTo: String?
    public var argv: [String]?
    public var key: [String]?
    public var ok: Bool?
    public var error: String?
    public var output: String?
    public var how: String?
    public var what: String?
    /// manual: what the user would run themselves (the MCP server's own command line)
    public var command: [String]?
    /// toml_set (Codex): the tools whose calls stop asking for approval, and the config lines that say so
    public var tools: [String]?
    public var lines: [String]?

    enum CodingKeys: String, CodingKey { case action, path, target, argv, key, ok, error, output, how, what, command, tools, lines, pointsTo = "points_to" }

    public init(action: String, path: String? = nil, target: String? = nil, pointsTo: String? = nil, argv: [String]? = nil,
                key: [String]? = nil, ok: Bool? = nil, what: String? = nil, how: String? = nil, command: [String]? = nil) {
        self.action = action; self.path = path; self.target = target; self.pointsTo = pointsTo; self.argv = argv
        self.key = key; self.ok = ok; self.what = what; self.how = how; self.command = command
    }

    public var changesSomething: Bool { action == "symlink" || action == "run" || action == "json_merge" || action == "toml_set" }
    /// Codex's per-tool approval for the reporting tools (agents.json mcp.approve), to be written or already there
    public var isApproval: Bool { action == "toml_set" || (action == "exists" && lines != nil) }
    /// "~/.codex/config.toml: mcp_servers.blurt.tools.{mark_fixed,get_item}.approval_mode = "approve""
    func approvalLine(_ t: (String) -> String) -> String? {
        guard let p = path, let k = key else { return nil }
        let names = tools ?? (lines ?? []).compactMap { l in l.split(separator: "]").first.map { String($0.split(separator: ".").last ?? "") } }
        guard !names.isEmpty else { return nil }
        let set = names.count == 1 ? names[0] : "{\(names.joined(separator: ","))}"
        return "\(t(p)): \(k.joined(separator: ".")).\(set).approval_mode = \"approve\""
    }

    /// What the change is about. agents.py names it only for `manual`; the rest follows from the shape: a link in the
    /// agent's skill folder is the skill, a command line or a config key is the MCP server.
    public enum Subject: String { case skill, mcp }
    public var subject: Subject {
        if let w = what { return w == "skill" ? .skill : .mcp }
        switch action {
        case "symlink", "conflict": return .skill
        case "exists": return argv == nil && key == nil ? .skill : .mcp
        default: return .mcp
        }
    }

    /// Where a change sits in the confirmation sheet, in this order: what Connect does, what the user has to handle,
    /// what is already in place and stays as it is.
    public enum Group: Int, Comparable {
        case change, needsYou, inPlace
        public static func < (a: Group, b: Group) -> Bool { a.rawValue < b.rawValue }
    }
    /// `otherIsBlurt`: for a conflict, the skill already at the path is another copy of Blurt (a checkout, an older
    /// install). It keeps working, so it is in place, not something to handle.
    public func group(otherIsBlurt: Bool) -> Group {
        if ok == false || action == "error" || action == "manual" { return .needsYou }
        if action == "conflict" { return otherIsBlurt ? .inPlace : .needsYou }
        return changesSomething ? .change : .inPlace
    }

    /// The exact command or path behind the change, for the sheet's details only (never its summary): the home folder
    /// as ~, arguments with spaces quoted. nil when there is nothing technical to show.
    public func technicalLine(home: String = NSHomeDirectory()) -> String? {
        let t = { (s: String) in InstallChange.tilde(s, home: home) }
        let words = { (a: [String]) in a.map { w -> String in let x = t(w); return x.contains(" ") ? "'\(x)'" : x }.joined(separator: " ") }
        switch action {
        case "symlink": return path.map { "\(t($0)) → \(t(target ?? "?"))" }
        case "conflict": return path.map { "\(t($0)) → \(t(pointsTo ?? "?"))" }
        case "run": return argv.map(words)
        case "json_merge": return path.map { "\(t($0)): \((key ?? []).joined(separator: "."))" }
        case "toml_set": return approvalLine(t)
        case "exists" where lines != nil: return approvalLine(t)
        case "exists":
            if let a = argv { return words(a) }
            if let p = path, let k = key { return "\(t(p)): \(k.joined(separator: "."))" }
            return path.map { p in pointsTo.map { "\(t(p)) → \(t($0))" } ?? t(p) }
        case "manual": return command.map(words)
        default: return path.map(t)
        }
    }

    /// "/Users/me/x" → "~/x" for `home` (the home itself → "~"); anything else as it is.
    public static func tilde(_ path: String, home: String = NSHomeDirectory()) -> String {
        let h = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard !h.isEmpty else { return path }
        if path == h { return "~" }
        return path.hasPrefix(h + "/") ? "~" + path.dropFirst(h.count) : path
    }

    /// For a conflict with another copy of Blurt: where that copy lives, as people know it — the checkout or install
    /// folder (".../bug-agent" for ".../bug-agent/skills/blurt"), else the skill folder itself.
    public var otherCopy: String? {
        guard let p = pointsTo else { return nil }
        let suffix = "/skills/blurt"
        return p.hasSuffix(suffix) && p.count > suffix.count ? String(p.dropLast(suffix.count)) : p
    }

    /// For a conflict: is what sits at the skill path another copy of Blurt (its SKILL.md says `name: blurt`)?
    public var conflictIsBlurt: Bool {
        guard action == "conflict", let p = pointsTo,
              let text = try? String(contentsOfFile: (p as NSString).appendingPathComponent("SKILL.md"), encoding: .utf8)
        else { return false }
        return text.split(separator: "\n").prefix(12).contains { $0.trimmingCharacters(in: .whitespaces) == "name: blurt" }
    }
}

public struct InstallPlan: Decodable {
    public var changes: [InstallChange]
    public var applied: Bool
    public init(changes: [InstallChange], applied: Bool) { self.changes = changes; self.applied = applied }

    /// Connect would change something (a preview whose every line is already in place offers Done instead).
    public var changesSomething: Bool { changes.contains(where: \.changesSomething) }
}

public enum AgentError: Error, CustomStringConvertible {
    case script(String)                   // the CLI said {"ok": false, "error": …}
    case unknownAgent(String)
    public var description: String {
        switch self {
        case .script(let s): return s
        case .unknownAgent(let s): return "unknown agent \(s)"
        }
    }
}

/// One human-readable progress line of a headless agent run; the UI picks the symbol from `kind` (no glyphs in the text).
public struct ProgressLine: Hashable {
    public enum Kind: String { case say, tool, edit, done, error, log }
    public var kind: Kind
    public var text: String
    public init(_ kind: Kind, _ text: String) { self.kind = kind; self.text = text }
}

// MARK: - Agents

public final class Agents {
    public static let shared = Agents()
    public init() {}

    var lang: String { Loc.language.hasPrefix("zh") ? "zh" : "en" }

    /// Every agent in the configured order (+ the ones not in it), with installed / login / why / fix. `ids`: only
    /// these (a sign-in probe of one agent takes a second or two; all of them can take ten).
    public func detect(login: Bool = true, repo: URL? = nil, ids: [String]? = nil) async throws -> AgentDetect {
        var args = ["detect", "--lang", lang]
        if !login { args.append("--no-login") }
        if let r = repo { args += ["--repo", r.path] }
        if let ids = ids, !ids.isEmpty { args += ["--ids", ids.joined(separator: ",")] }
        let r = try await SkillCLI.shared.run("agents.py", args, timeout: 90)
        guard r.ok, let d = r.decode(AgentDetect.self) else { throw AgentError.script(r.errorText) }
        if login { rememberLogin(d) }
        return d
    }

    /// What the last sign-in checks said, per agent (kept in run/agents-login.json across launches): a hand-off
    /// panel opens on an agent that works instead of one that turns out signed out seconds later. A day old at most.
    public struct LoginCache: Codable, Equatable {
        public var at: Date
        public var states: [String: String]     // id → ready | configured | logged_out | unknown | not_installed
        public var fix: [String: String]
        public init(at: Date, states: [String: String], fix: [String: String]) { self.at = at; self.states = states; self.fix = fix }
        public func loggedOut(_ id: String) -> Bool { states[id] == "logged_out" }
        public func knows(_ id: String) -> Bool { states[id] != nil }
        /// Folds in a newer check of some agents.
        public func merging(_ d: AgentDetect, at now: Date) -> LoginCache {
            var c = self
            c.at = now
            for a in d.agents { c.states[a.id] = a.state; c.fix[a.id] = a.fix.isEmpty ? nil : a.fix }
            return c
        }
    }
    public static let loginCacheMaxAge: TimeInterval = 24 * 3600
    var loginCacheURL: URL { BlurtPaths.home.appendingPathComponent("run/agents-login.json") }

    public var loginCache: LoginCache? {
        guard let d = try? Data(contentsOf: loginCacheURL) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        guard let c = try? dec.decode(LoginCache.self, from: d), Date().timeIntervalSince(c.at) < Self.loginCacheMaxAge else { return nil }
        return c
    }

    func rememberLogin(_ d: AgentDetect) {
        let c = (loginCache ?? LoginCache(at: Date(), states: [:], fix: [:])).merging(d, at: Date())
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        guard let data = try? enc.encode(c) else { return }
        try? FileManager.default.createDirectory(at: loginCacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: loginCacheURL, options: .atomic)
    }

    /// Every registry id (agents.py detect only lists the configured order; agents left out of record.agents are
    /// still shown in Settings so they can be turned back on).
    public func detectAll(login: Bool = true, fresh: Bool = false) async throws -> AgentDetect {
        let ids = registryIDs()
        var args = ["detect", "--lang", lang, "--ids", ids.joined(separator: ",")]
        if !login { args.append("--no-login") }
        if fresh { args.append("--fresh") }
        let r = try await SkillCLI.shared.run("agents.py", args, timeout: 90)
        guard r.ok, var d = r.decode(AgentDetect.self) else { throw AgentError.script(r.errorText) }
        if login { rememberLogin(d) }
        // configured order first, then the rest in registry order
        let pos = Dictionary(uniqueKeysWithValues: d.order.enumerated().map { ($1, $0) })
        d.agents.sort { (pos[$0.id] ?? 1000 + (ids.firstIndex(of: $0.id) ?? 0)) < (pos[$1.id] ?? 1000 + (ids.firstIndex(of: $1.id) ?? 0)) }
        return d
    }

    /// Ids in agents.json (scripts/ of the skill, else the copy bundled in the app), plus record.agent_defs.
    public func registryIDs() -> [String] {
        var urls = [BlurtPaths.scripts.appendingPathComponent("agents.json")]
        if let u = Bundle.main.url(forResource: "agents", withExtension: "json") { urls.append(u) }
        var ids: [String] = []
        for u in urls {
            if let d = try? Data(contentsOf: u), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let list = o["agents"] as? [[String: Any]] {
                ids = list.compactMap { $0["id"] as? String }
                break
            }
        }
        for k in ((Config.shared["record.agent_defs"] as? [String: Any]) ?? [:]).keys.sorted() where !ids.contains(k) { ids.append(k) }
        return ids
    }

    /// `agents.py manual`: what any other agent needs (the skill folder, the MCP server as JSON and as a command, a
    /// prompt that has the agent set itself up).
    public func manual() async throws -> AgentManual {
        let r = try await SkillCLI.shared.run("agents.py", ["manual", "--lang", lang], timeout: 30)
        guard r.ok, let m = r.decode(AgentManual.self) else { throw AgentError.script(r.errorText) }
        return m
    }

    /// `agents.py custom NAME`: the user's own agent in record.agent_defs → its id.
    public func addCustom(_ name: String) async throws -> String {
        let r = try await SkillCLI.shared.run("agents.py", ["custom", name], timeout: 30)
        guard r.ok, let id = r.json?["id"] as? String else { throw AgentError.script(r.errorText) }
        return id
    }

    /// $BLURT_HOME/run/mcp-clients.json: client name → when it last started the blurt MCP server (the app's own runs
    /// left out). agents.py record_mcp_client writes it.
    public static func mcpClients(home: URL = BlurtPaths.home) -> [String: Double] {
        guard let d = try? Data(contentsOf: home.appendingPathComponent("run/mcp-clients.json")),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let c = o["clients"] as? [String: Any] else { return [:] }
        var out: [String: Double] = [:]
        for (k, v) in c {
            guard let e = v as? [String: Any], e["via"] as? String != "app", let at = e["at"] as? Double else { continue }
            out[k] = at
        }
        return out
    }

    /// record.agents (exclusive: only these, in this order). nil = the registry default.
    public var order: [String]? {
        get {
            if let a = Config.shared["record.agents"] as? [String] { return a }
            if let s = Config.shared["record.agents"] as? String { return s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            return nil
        }
        set { Config.shared.set("record.agents", newValue) }
    }

    /// An agent's models (agents.py models: agents.json's list or the CLI's own cache — no network, no tokens), the
    /// CLI's configured default when it can be read, and the processing model / effort in effect.
    public func models(_ id: String) async throws -> AgentModels {
        let r = try await SkillCLI.shared.run("agents.py", ["models", id], timeout: 30)
        guard r.ok, let m = r.decode(AgentModels.self) else { throw AgentError.script(r.errorText) }
        return m
    }

    /// record.agent_processing.<id>.<kind> = {model, effort}: what organizing runs of that kind use ("cheapest" /
    /// "default" / an id; nil = the default). ProcessingSpec.swift has the rules.
    public func setProcessing(_ id: String, kind: ProcessingKind, model: String?, effort: String?) {
        var all = Config.shared["record.agent_processing"] as? [String: Any] ?? [:]
        all[id] = ProcessingSpec.setting(all[id], kind: kind, model: model, effort: effort)
        Config.shared.set("record.agent_processing", all.isEmpty ? nil : all)
    }

    /// The user's own choice for `kind` (nil = not changed from the default).
    public func processingSetting(_ id: String, kind: ProcessingKind) -> (model: String?, effort: String?) {
        let o = ProcessingSpec.of((Config.shared["record.agent_processing"] as? [String: Any])?[id], kind)
        return (o["model"], o["effort"])
    }

    public func command(_ id: String, mode: String, prompt: String, repo: URL, vars: [String: String] = [:],
                        events: Bool = true) async throws -> AgentCommand {
        // the prompt goes through a file: no argv length limits, nothing to quote
        let pf = BlurtPaths.home.appendingPathComponent("prompts")
        try? FileManager.default.createDirectory(at: pf, withIntermediateDirectories: true)
        let f = pf.appendingPathComponent("in-\(UUID().uuidString.prefix(8)).md")
        try Data(prompt.utf8).write(to: f)
        defer { try? FileManager.default.removeItem(at: f) }
        var args = ["command", id, mode, "--prompt-file", f.path, "--repo", repo.path]
        for (k, v) in vars.sorted(by: { $0.key < $1.key }) { args += ["--var", "\(k)=\(v)"] }
        if !events { args.append("--no-events") }
        let r = try await SkillCLI.shared.run("agents.py", args, timeout: 30)
        guard r.ok, let c = r.decode(AgentCommand.self) else { throw AgentError.script(r.errorText) }
        return c
    }

    /// The environment `agents.py install` runs in: the full login environment, never scrubbed of CODEX_HOME /
    /// CLAUDE_CONFIG_DIR / KIMI_CODE_HOME — those say which config gets written. Values the app itself was started with
    /// win over the login shell's (an explicit relocation, e.g. tests). BLURT_AGENT_HOME (tests) replaces HOME, so
    /// skill links under ~/.claude/skills, ~/.agents/skills… land in a scratch home.
    public func installEnvironment() -> [String: String] {
        var env = SkillCLI.shared.environment()
        let mine = ProcessInfo.processInfo.environment
        for k in ["CODEX_HOME", "CLAUDE_CONFIG_DIR", "KIMI_CODE_HOME", "XDG_CONFIG_HOME"] { if let v = mine[k] { env[k] = v } }
        if let h = mine["BLURT_AGENT_HOME"] { env["HOME"] = h }
        return env
    }

    /// `agents.py install ID [--skill] [--mcp] [--dry-run]`. Always preview with dryRun first.
    public func install(_ id: String, skill: Bool = true, mcp: Bool = true, dryRun: Bool) async throws -> InstallPlan {
        var args = ["install", id]
        if skill { args.append("--skill") }
        if mcp { args.append("--mcp") }
        if dryRun { args.append("--dry-run") }
        let env = installEnvironment()
        let saved = SkillCLI.shared.environment
        let cli = SkillCLI()
        cli.environment = { env }
        _ = saved
        let r = try await cli.run("agents.py", args, env: ["BLURT_INSTALL": "1"], timeout: 120)
        guard let plan = r.decode(InstallPlan.self) else { throw AgentError.script(r.errorText) }
        return plan
    }
}
