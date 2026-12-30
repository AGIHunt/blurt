// The Python the skill's scripts run on when the app starts them. The packages they need (sherpa-onnx, mlx) come ready
// built for some Python versions and one processor only; on any other, uv builds them from source and fails. The version
// is scripts/.python-version (#47), but what the user has set up for their own work still got in front of it: UV_PYTHON,
// uv told never to download a Python, a PYTHONPATH from ~/.zshrc, or an Intel Python 3.14 first on the PATH of an Apple
// silicon Mac (from an Intel Homebrew or Anaconda; mlx has no Intel build). So the app asks uv for that version for
// this Mac's own processor: one already here is used, else uv downloads its own copy (about 20 MB) beside the user's,
// which is never changed. Only for our scripts, never for the agents and terminals the app opens.
import Foundation

public enum ScriptPython {
    /// npmmirror's copy of the builds uv downloads from GitHub (setup.rs PYTHON_MIRROR), where the mirrors are on
    static let mirrorURL = "https://registry.npmmirror.com/-/binary/python-build-standalone"
    /// what would put another Python's packages in front of the script's own
    public static let dropped = ["PYTHONPATH", "PYTHONHOME", "PYTHONSTARTUP", "VIRTUAL_ENV", "UV_NO_MANAGED_PYTHON", "UV_MANAGED_PYTHON"]

    /// `env` for a `uv run` of one of our scripts. `version`: scripts/.python-version's ("3.14"; nil: uv decides).
    public static func environment(_ env: [String: String], version: String?, appleSilicon: Bool, mirror: Bool) -> [String: String] {
        var e = env.filter { !dropped.contains($0.key) }
        e["UV_PYTHON"] = version.map { "cpython-\($0)-macos-\(appleSilicon ? "aarch64" : "x86_64")" }
        e["UV_PYTHON_PREFERENCE"] = "managed"
        e["UV_PYTHON_DOWNLOADS"] = "automatic"
        if mirror, e["UV_PYTHON_INSTALL_MIRROR"] == nil { e["UV_PYTHON_INSTALL_MIRROR"] = mirrorURL }
        return e
    }

    /// The same for this Mac and the skill in use.
    public static func environment(_ env: [String: String]) -> [String: String] {
        let text = try? String(contentsOf: BlurtPaths.scripts.appendingPathComponent(".python-version"), encoding: .utf8)
        return environment(env, version: text.flatMap { version(in: $0) }, appleSilicon: appleSilicon, mirror: ModelBundle.mirror)
    }

    /// The version in a .python-version file: its one line that isn't a comment.
    static func version(in text: String) -> String? {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// the Mac's processor, also when the app itself runs under Rosetta
    static let appleSilicon: Bool = {
        var v: Int32 = 0, n = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &v, &n, nil, 0) == 0 && v == 1
    }()
}
